import 'dart:async';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app.dart';
import '../../core/services/deep_links.dart';
import '../../core/services/telemetry.dart';
import '../../core/api/dto/notification_dto.dart';
import '../../core/api/dto/task_event_dto.dart';
import '../../core/api/dto/slot_dto.dart';
import '../../core/api/dto/task_dto.dart';
import '../../core/api/dto/voice_dto.dart';
import '../../core/data/models/user_profile.dart';
import '../../core/data/attention.dart';
import '../../core/data/schedule_diff.dart';
import '../../core/data/stores/behavior_profile_store.dart';
import '../../core/data/repositories/task_repository.dart';
import '../../core/data/stores/commitment_store.dart';
import '../../core/data/stores/notification_inbox_store.dart';
import '../../core/data/repositories/notification_repository.dart';
import '../../core/notifications/notification_sync.dart';
import '../../core/data/stores/schedule_slot_store.dart';
import '../../core/data/stores/task_store.dart';
import '../../core/data/stores/user_profile_store.dart';
import '../../core/api/backend_time.dart';
import '../../core/notifications/notification_planner.dart';
import '../../core/notifications/notification_prefs.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/speech_service.dart';
import '../../core/services/update_check.dart';
import '../../shared/widgets/pattern_background.dart';
import '../../shared/widgets/page_dots.dart';
import '../../shared/widgets/theme_toggle.dart';
import '../onboarding/pages/weekly_setup_page.dart';
import '../settings/calendar_settings_screen.dart';
import '../settings/settings_screen.dart';
import '../settings/sleep_sheet.dart';
import '../splash/splash_screen.dart';
import '../voice/voice_sheet.dart';
import '../../core/utils/time_utils.dart';
import '../../shared/theme/accents.dart';
import '../assistant/assistant_chat.dart';
import '../assistant/assistant_screen.dart';
import '../avatar/saarthi_avatar.dart';
import 'greetings.dart';
import 'widgets/attention_section.dart';
import 'widgets/dashboard_page.dart';
import 'widgets/enzo_speech.dart';
import 'widgets/insights_page.dart';
import 'widgets/move_task_sheet.dart';
import 'widgets/notification_inbox_sheet.dart';
import 'widgets/plan_changes_sheet.dart';
import 'widgets/proposal_sheet.dart';
import 'widgets/reminder_dialog.dart';
import 'widgets/task_action_sheet.dart';
import 'widgets/task_editor_dialog.dart';
import 'widgets/task_history_sheet.dart';
import 'widgets/timeline_view.dart';
import 'widgets/week_agenda.dart';
import '../tasks/tasks_screen.dart';
import 'widgets/week_strip.dart';
import '../../shared/theme/shapes.dart';
import '../../shared/theme/palette.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.profile});

  final UserProfile profile;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final PageController _pageController = PageController();

  /// Incremented on every day tap, so the timeline can tell a deliberate
  /// "go here" from the date changing underneath it as the user scrolls.
  int _scrollRequest = 0;

  /// Geometry of the bottom-right control stack.
  ///
  /// Inset of Enzo's button from the bottom-left corner.
  static const double _fabInset = 26;
  static const double _enzoSize = 84;

  /// The ✨ button's diameter; ⋯ is 48 and centred on it.
  static const double _planSize = 60;
  late DateTime _selectedDate;
  StreamSubscription<NotificationTap>? _notificationTaps;

  /// Re-checks every minute whether it is quiet hours (Saarthi dozes then).
  Timer? _moodClock;
  int _homePageIndex = 0;

  /// Picked once per visit so the header does not change on every rebuild.
  /// Only the greeting is fixed; the name is filled in at build time, so an
  /// edited name still shows up.
  late final Greeting _greeting;

  /// The timeline page shows the next two weeks as a list instead of a day.
  bool _weekView = false;

  /// The "Needs attention" row whose answer is being sent.
  String? _attentionBusy;

  /// Pieces of split tasks answered "On track", by [AttentionItem.key]. Kept
  /// on the device: the server has nowhere to record it.
  Set<String> _onTrack = {};
  static const _onTrackKey = 'attention.onTrack';

  @override
  void initState() {
    super.initState();
    _loadOnTrack();
    // While Enzo says something, he looks up at his speech bubble and nods.
    final avatar = context.read<AvatarController>();
    _enzoSays
      ..onSpeak = () {
        avatar.gaze = const Offset(0.45, -0.8);
        avatar.nod();
      }
      ..onQuiet = () => avatar.gaze = null;
    final now = DateTime.now();
    _selectedDate = DateTime(now.year, now.month, now.day);
    _greeting = pickGreeting(now);

    // Stores live above this screen now (see the MultiProvider in app.dart), so
    // they are loaded rather than constructed, and never disposed here — the
    // old code created its own instances and disposed them with the screen,
    // which meant state died on navigation.
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadEverything());

    // After the first frame: changing the mood notifies listeners, which is
    // not allowed while this screen is still being built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateRestingMood());
    _moodClock = Timer.periodic(
      const Duration(minutes: 1),
      (_) => _updateRestingMood(),
    );

    // Taps on the home-screen widget: now, and the one that launched the app.
    PendingChat.changes.addListener(_onPendingChat);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onPendingChat());

    // Taps on reminders, while running and the one that launched the app.
    final notifications = context.read<NotificationService>();
    _notificationTaps = notifications.taps.listen(_onNotificationTap);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final tap = await notifications.launchTap();
      if (tap != null && mounted) await _onNotificationTap(tap);
    });
  }

  /// Sleepy during the user's quiet hours, otherwise idle. Reactions
  /// (celebrate, concerned) return to this.
  void _updateRestingMood() {
    if (!mounted) return;
    final prefs = context.read<NotificationPrefsStore>().prefs;
    final h = istNow().hour;
    final quiet = prefs.quietStart == prefs.quietEnd
        ? false
        : prefs.quietStart > prefs.quietEnd
        ? h >= prefs.quietStart || h < prefs.quietEnd
        : h >= prefs.quietStart && h < prefs.quietEnd;
    final avatar = context.read<AvatarController>();
    final resting = quiet ? AvatarMood.sleepy : AvatarMood.idle;
    if (avatar.mood == AvatarMood.idle || avatar.mood == AvatarMood.sleepy) {
      avatar.mood = resting;
    }
  }

  /// The widget asked for Enzo's chat (listening, if the mic was tapped),
  /// with one transition whatever is showing:
  /// - the chat already in front: it just starts listening or typing;
  /// - Home in front: the chat slides in, as when Enzo is tapped;
  /// - another screen in front: the chat slides in over it, and the screens
  ///   in between are dropped underneath, rather than popping one by one.
  /// Deferred a microtask, because taking the request notifies the listener
  /// this runs in.
  void _onPendingChat() {
    Future.microtask(() {
      if (!mounted) return;
      final link = PendingChat.take();
      if (link == null) return;
      if (AssistantScreen.wakeIfInFront(listen: link.voice)) return;
      final route = AssistantScreen.route(
        name: widget.profile.name,
        listen: link.voice,
        focus: !link.voice,
      );
      final navigator = Navigator.of(context);
      if (ModalRoute.of(context)?.isCurrent ?? true) {
        navigator.push(route);
      } else {
        navigator.pushAndRemoveUntil(route, (r) => r.isFirst);
      }
    });
  }

  @override
  void dispose() {
    _enzoSays.dispose();
    PendingChat.changes.removeListener(_onPendingChat);
    _moodClock?.cancel();
    _notificationTaps?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _loadEverything() async {
    if (!mounted) return;
    await Future.wait([
      context.read<TaskStore>().load(),
      context.read<CommitmentStore>().load(),
      context.read<ScheduleSlotStore>().loadDay(_selectedDate),
    ]);
    if (!mounted) return;
    _reportAnyError();
    // Opened straight into the chat (the home-screen widget): no sheets or
    // dialogs popping up over it. They'll be asked on a later launch.
    if (ModalRoute.of(context)?.isCurrent == false) return;
    await _maybeAskSleep();
    if (mounted) await UpdateCheck.maybeOffer(context);
  }

  /// Asked once per launch until answered. The planner uses the whole day, and
  /// plans made on the server (voice, "more time") only respect the night once
  /// the user's sleep is saved.
  bool _askedSleep = false;
  Future<void> _maybeAskSleep() async {
    final store = context.read<CommitmentStore>();
    if (_askedSleep || !store.hasLoaded || store.hasSleep) return;
    _askedSleep = true;
    await SleepSheet.show(context);
  }

  /// Planning needs the user's sleep first. True when it is set (or cannot be
  /// checked, offline), false if the user closed the question.
  Future<bool> _ensureSleep() async {
    final store = context.read<CommitmentStore>();
    if (!store.hasLoaded || store.hasSleep) return true;
    final saved = await SleepSheet.show(
      context,
      intro:
          'Before Saarthi plans, tell it when you sleep. It can use early '
          'mornings and late nights now, and will keep your sleep free.',
    );
    if (!saved) _snack('Planning needs your sleep times first.');
    return saved;
  }

  /// Surface whichever store failed. Errors are held on the stores rather than
  /// thrown so a failed request cannot tear down the screen mid-build.
  void _reportAnyError() {
    final message =
        context.read<TaskStore>().error ??
        context.read<ScheduleSlotStore>().error ??
        context.read<CommitmentStore>().error;
    if (message == null) return;
    _snack(message);
    context.read<TaskStore>().clearError();
    context.read<ScheduleSlotStore>().clearError();
    context.read<CommitmentStore>().clearError();
  }

  /// Home's messages ("Task completed.") come from Enzo in his corner, as a
  /// speech bubble, rather than a bar along the bottom.
  final _enzoSays = EnzoSays();

  void _snack(String message) {
    if (!mounted) return;
    _enzoSays.say(message);
  }

  void _onDateSelected(DateTime date) {
    setState(() {
      _selectedDate = date;
      _scrollRequest++;
    });
    context.read<ScheduleSlotStore>().focusDay(date);
  }

  /// The timeline scrolled a different day under the viewport.
  ///
  /// Kept separate from [_onDateSelected] so the direction of travel stays
  /// clear: this one follows the scroll, that one drives it.
  void _onTimelineDateChanged(DateTime date) {
    if (isSameDate(date, _selectedDate)) return;
    setState(() => _selectedDate = date);
    context.read<ScheduleSlotStore>().focusDay(date);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        // Shrinks to fit rather than truncating: the longer greetings plus a
        // long name overrun the space left by the three actions, and an
        // ellipsis would cut off the name, which is the point of the line.
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(formatGreeting(_greeting, widget.profile.name)),
        ),
        actions: [
          ValueListenableBuilder<ThemeMode>(
            valueListenable: themeNotifier,
            builder: (context, currentMode, _) => ThemeToggle(
              isDark: currentMode != ThemeMode.light,
              onChanged: (dark) =>
                  themeNotifier.value = dark ? ThemeMode.dark : ThemeMode.light,
            ),
          ),
          // The fixed-schedule editor moved into Settings to make room.
          Consumer<NotificationInboxStore>(
            builder: (context, inbox, _) => IconButton(
              key: const ValueKey('inbox-bell'),
              onPressed: _openInbox,
              tooltip: inbox.due.isEmpty
                  ? 'Notifications'
                  : '${inbox.due.length} waiting for you',
              icon: Badge(
                isLabelVisible: inbox.unseenCount > 0,
                label: Text('${inbox.unseenCount}'),
                child: Icon(
                  inbox.due.isEmpty
                      ? Icons.notifications_none
                      : Icons.notifications_active_outlined,
                ),
              ),
            ),
          ),
          // Sign-out lives in Settings now, which also leaves the greeting
          // more room than three actions did.
          IconButton(
            onPressed: _openSettings,
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      extendBodyBehindAppBar: true,
      body: Stack(
        children: [
          const Positioned.fill(child: PatternBackground()),
          SafeArea(
            // No toolbar offset of our own here. With `extendBodyBehindAppBar`
            // the Scaffold already hands the body a top padding of
            // `appBarHeight + viewPadding.top`, which this SafeArea consumes,
            // so the `EdgeInsets.only(top: kToolbarHeight)` that used to wrap
            // this Column counted the app bar a second time and left roughly
            // 56pt of dead space between the header and the page content.
            child: Column(
              children: [
                const SizedBox(height: 8),
                PageDots(current: _homePageIndex, count: 3),
                const SizedBox(height: 8),
                // What the planner moved since the user last looked: their
                // own plan runs, and the server's stretches and re-plans.
                Selector<ScheduleSlotStore, List<ScheduleChange>>(
                  selector: (_, store) => store.changes,
                  builder: (context, changes, _) => AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    child: changes.isEmpty
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                            child: PlanChangesBanner(
                              key: const ValueKey('plan-changes-banner'),
                              changes: changes,
                              onOpen: _showChanges,
                              onDismiss: () => context
                                  .read<ScheduleSlotStore>()
                                  .acknowledgeChanges(),
                            ),
                          ),
                  ),
                ),
                Expanded(
                  child: PageView(
                    controller: _pageController,
                    onPageChanged: (value) {
                      setState(() => _homePageIndex = value);
                      // Fetched on first reveal, not in _loadEverything: a
                      // profile build is expensive and most sessions never
                      // open this page.
                      if (value == 2) {
                        context.read<BehaviorProfileStore>().ensureLoaded();
                      }
                    },
                    children: [
                      _buildDashboardPage(),
                      _buildTimelinePage(theme),
                      _buildInsightsPage(),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Outside the PageView so it is on every page; bottom-left so it
          // clears the timeline's Plan/menu stack on the right. The SafeArea
          // puts it on the same baseline as those, which sit inside one.
          Positioned(
            left: _fabInset,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: _fabInset),
                child: _voiceButton(theme),
              ),
            ),
          ),
          // What Enzo says: a speech bubble just above his head, its tail
          // pointing down at him. It stops short of the corner buttons'
          // column, so the stacked ⋯ never covers it.
          Positioned(
            left: _fabInset,
            right: 20 + _planSize + 12,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.only(
                  bottom:
                      _fabInset +
                      SaarthiAvatar.headCentreFromBottom(_enzoSize) * 2 +
                      2,
                ),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: EnzoSpeechBubble(says: _enzoSays),
                ),
              ),
            ),
          ),
          // Bottom right, level with Enzo: ⋯ and ✨, on Today and the
          // timeline (not on Insights, which has nothing to plan).
          Positioned(
            right: 20,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                // Centred on Enzo's head (which sits low in its box, below
                // the room it keeps for hops), not on the box.
                padding: EdgeInsets.only(
                  bottom:
                      _fabInset +
                      SaarthiAvatar.headCentreFromBottom(_enzoSize) -
                      _planSize / 2,
                ),
                child: IgnorePointer(
                  ignoring: _homePageIndex == 2,
                  child: AnimatedOpacity(
                    opacity: _homePageIndex == 2 ? 0 : 1,
                    duration: const Duration(milliseconds: 180),
                    child: _cornerActions(theme),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Saarthi itself is the assistant button: tap to chat, long-press for a
  /// quick voice command. Its mood follows what is happening in the app.
  Widget _voiceButton(ThemeData theme) {
    return Tooltip(
      message: 'Talk to Enzo (hold for a quick voice command)',
      child: Semantics(
        button: true,
        label: 'Talk to Enzo',
        child: GestureDetector(
          key: const ValueKey('assistant-button'),
          onTap: () => AssistantScreen.open(context, name: widget.profile.name),
          onLongPress: () {
            HapticFeedback.mediumImpact();
            _startVoice();
          },
          child: SaarthiAvatar(
            size: _enzoSize,
            controller: context.read<AvatarController>(),
            semanticLabel: '',
          ),
        ),
      ),
    );
  }

  /// The dashboard always reports *today*, regardless of which day the timeline
  /// is showing — it is a "how am I doing" panel, not a browser.
  Widget _buildDashboardPage() {
    return Consumer3<TaskStore, ScheduleSlotStore, NotificationInboxStore>(
      builder: (context, taskStore, slotStore, inbox, _) {
        final today = DateTime.now();
        final now = istNow();
        final attention = needsAttention(
          tasks: taskStore.tasks,
          due: inbox.due,
          upcoming: slotStore.latestSnapshot,
          todaySlots: slotStore.slotsOn(now),
          now: now,
          dropped: {
            for (final c in slotStore.changes)
              if (c.kind == ScheduleChangeKind.dropped) c.taskId,
          },
          dismissed: _onTrack,
          proposed: slotStore.proposed,
          sessions: slotStore.upcomingSlots,
          commitments: context.watch<CommitmentStore>().commitments,
        );
        return DashboardPage(
          attention: attention.isEmpty
              ? null
              : AttentionSection(
                  items: attention,
                  busyKey: _attentionBusy,
                  onAction: _onAttention,
                  onDismiss: _dismissAttention,
                  onTaskTap: (item) => _openTaskById(item.task.id),
                ),
          // Today's slots read straight out of the cache, rather than whichever
          // day the timeline happens to be focused on. The store holds many
          // days now, so the dashboard no longer has to blank itself the moment
          // the user scrolls the timeline to another date — which, with a
          // continuous scroll, would otherwise happen constantly.
          todaySlots: slotStore.slotsOn(today),
          tasks: taskStore.tasks,
          unplannedCount: taskStore.unplanned.length,
          isLoading: taskStore.isLoading || slotStore.isLoading,
        );
      },
    );
  }

  /// Insights reads two sources: the server's behaviour profile, and the local
  /// task list for the one denominator the profile does not publish.
  Widget _buildInsightsPage() {
    return Consumer2<BehaviorProfileStore, TaskStore>(
      builder: (context, profileStore, taskStore, _) {
        // Also when the app opens on this page, not only after a swipe to it
        // (the store's own gate makes repeat calls free).
        if (_homePageIndex == 2) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) profileStore.ensureLoaded();
          });
        }
        return InsightsPage(
          tasks: taskStore.tasks,
          profile: profileStore.profile,
          measuredTaskCount: taskStore.timedCompletedCount,
          isLoading: profileStore.isLoading,
          error: profileStore.error,
          onRefresh: profileStore.refresh,
          onRetry: profileStore.load,
          modelStatus: profileStore.modelStatus,
          energyCurve: profileStore.energyCurve,
        );
      },
    );
  }

  /// The timeline page: the week, one row of controls, then the day.
  ///
  /// A plain column, nothing floating over the timeline: the Day/Week switch,
  /// the date pill and the two round buttons used to sit on top of the
  /// sessions and hide the first and last of them.
  Widget _buildTimelinePage(ThemeData theme) {
    return Consumer2<ScheduleSlotStore, CommitmentStore>(
      builder: (context, slotStore, commitmentStore, _) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
              child: WeekStrip(
                today: DateTime.now(),
                visibleDate: _selectedDate,
                onDateSelected: _onDateSelected,
              ),
            ),
            _controlRow(theme, slotStore),
            Expanded(
              child: Stack(
                children: [
                  // Sessions dissolve into the header at the top and behind
                  // Enzo and the corner buttons at the bottom, instead of
                  // being cut off on a hard line.
                  _FadeEdges(
                    child: _weekView
                        ? WeekAgenda(
                            slots: slotStore.upcomingSlots,
                            now: istNow(),
                            isLoaded: slotStore.hasUpcoming,
                            onSlotTap: _onSlotTap,
                            onDayTap: (day) {
                              setState(() => _weekView = false);
                              _onDateSelected(day);
                            },
                            onRefresh: () =>
                                slotStore.checkForChanges(refreshDays: false),
                            waitingCount: context
                                .watch<TaskStore>()
                                .unplanned
                                .length,
                            onWaitingTap: _openTasks,
                            statusOf: (id) =>
                                context.read<TaskStore>().byId(id)?.status,
                            isProposed: slotStore.isProposed,
                          )
                        : TimelineView(
                            selectedDate: _selectedDate,
                            scrollRequest: _scrollRequest,
                            commitmentsForDate: commitmentStore.forDate,
                            slotsForDate: slotStore.slotsOn,
                            isDayLoaded: slotStore.isDayLoaded,
                            onDayNeeded: slotStore.ensureDay,
                            onVisibleDateChanged: _onTimelineDateChanged,
                            onSlotTap: _onSlotTap,
                            onSlotLongPress: (slot) =>
                                _editFromLongPress(slot.taskId),
                            onSlotMoved: _onSlotDragged,
                            isProposed: slotStore.isProposed,
                            // Open tasks due that day, as red lines.
                            deadlinesForDate: (day) => [
                              for (final t in context.read<TaskStore>().tasks)
                                if (t.deadline != null &&
                                    isSameDate(t.deadline!, day) &&
                                    t.status != TaskStatus.completed &&
                                    t.status != TaskStatus.abandoned &&
                                    t.status != TaskStatus.skipped)
                                  TimelineDeadline(
                                    taskId: t.id,
                                    title: t.title,
                                    at: t.deadline!,
                                  ),
                            ],
                          ),
                  ),
                  if (slotStore.isLoading)
                    const Positioned(
                      top: 8,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// Under the week: which day this is (tap for any date), and Day or Week.
  /// The page's two actions sit in the bottom-right corner ([_cornerActions]).
  Widget _controlRow(ThemeData theme, ScheduleSlotStore slotStore) {
    final today = DateTime.now();
    final onToday = isSameDate(_selectedDate, today);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: _weekView
                  ? Text(
                      'Next two weeks',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    )
                  : InkWell(
                      key: const ValueKey('date-title'),
                      borderRadius: BorderRadius.circular(10),
                      onTap: _showDatePicker,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                // The weekday is on the selected day in the
                                // strip above; with the Today button and the
                                // switch beside it, "Mon, 30 Nov" didn't fit.
                                onToday
                                    ? 'Today'
                                    : DateFormat('d MMM').format(_selectedDate),
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.expand_more,
                              size: 20,
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
          if (!_weekView && !onToday)
            TextButton(
              onPressed: () => _onDateSelected(today),
              child: const Text('Today'),
            ),
          _viewSwitch(),
        ],
      ),
    );
  }

  /// Day: the timeline. Week: the next two weeks as a list.
  Widget _viewSwitch() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final style = theme.textTheme.labelLarge?.copyWith(
      fontWeight: FontWeight.w600,
    );
    // The platform's own segmented control: a quiet track, the choice on a
    // raised thumb.
    return CupertinoSlidingSegmentedControl<bool>(
      key: const ValueKey('day-week-switch'),
      groupValue: _weekView,
      backgroundColor: theme.colorScheme.onSurface.withValues(
        alpha: isDark ? 0.10 : 0.07,
      ),
      thumbColor: isDark ? const Color(0xFF424B62) : Colors.white,
      padding: const EdgeInsets.all(3),
      children: {
        false: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text('Day', style: style),
        ),
        true: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text('Week', style: style),
        ),
      },
      onValueChanged: (v) {
        if (v == null) return;
        setState(() => _weekView = v);
        if (_weekView) {
          // Fresh, not whatever the last sync saw.
          context.read<ScheduleSlotStore>().checkForChanges(refreshDays: false);
        }
      },
    );
  }

  /// The corner pair, stacked: ⋯ (smaller) above ✨ (the main action, Enzo's
  /// orange), which stays level with Enzo's head. Two separate buttons with
  /// a gap, not one bar.
  Widget _cornerActions(ThemeData theme) {
    return Consumer2<TaskStore, ScheduleSlotStore>(
      builder: (context, taskStore, slotStore, _) {
        final waiting = taskStore.unplanned.length;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _actionMenu(theme, waiting),
            const SizedBox(height: 12),
            _planDayButton(theme, waiting, slotStore.isPlanning),
          ],
        );
      },
    );
  }

  /// ✨: give the waiting tasks a time (or, with none waiting, offer the full
  /// re-plan), with a count of what a tap will place. The page's main action,
  /// so the biggest and the only solid orange.
  Widget _planDayButton(ThemeData theme, int waiting, bool isPlanning) {
    return Tooltip(
      message: isPlanning
          ? 'Planning…'
          : waiting > 0
          ? 'Find times for $waiting waiting task${waiting == 1 ? '' : 's'}'
          : 'Re-plan everything',
      child: Material(
        key: const ValueKey('plan-button'),
        color: kNowAccent,
        shape: const CircleBorder(),
        elevation: 3,
        shadowColor: Colors.black.withValues(alpha: 0.4),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: isPlanning ? null : _placeWaiting,
          child: SizedBox(
            width: _planSize,
            height: _planSize,
            child: isPlanning
                ? const Padding(
                    padding: EdgeInsets.all(18),
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Palette.cream,
                    ),
                  )
                : Badge(
                    isLabelVisible: waiting > 0,
                    label: Text('$waiting'),
                    offset: const Offset(8, -8),
                    child: const Icon(
                      Icons.auto_awesome,
                      color: Palette.cream,
                      size: 26,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  /// ⋯: add a task, Tasks, re-plan, clear. 48pt. Trying it out (1 Dec):
  /// the opposite of the cards' surface, white at night and slate by day.
  Widget _actionMenu(ThemeData theme, int unplannedCount) {
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: isDark ? Colors.white : const Color(0xFF343C50),
      shape: const CircleBorder(),
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: 0.35),
      clipBehavior: Clip.antiAlias,
      child: PopupMenuButton<String>(
        key: const ValueKey('more-button'),
        color: theme.colorScheme.surface,
        onSelected: (value) {
          switch (value) {
            case 'add':
              _showAddTaskDialog();
            case 'unplanned':
              _openTasks();
            case 'reshuffle':
              _confirmReshuffle();
            case 'clear':
              _confirmClearSchedule();
          }
        },
        itemBuilder: (context) => [
          const PopupMenuItem<String>(
            value: 'add',
            child: Row(
              children: [
                Icon(Icons.add, size: 20),
                SizedBox(width: 12),
                Text('Add task'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'unplanned',
            child: Row(
              children: [
                const Icon(Icons.checklist_rounded, size: 20),
                const SizedBox(width: 12),
                const Text('Tasks'),
                if (unplannedCount > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: AppShapes.decoration(
                      radius: 6,
                      color: theme.colorScheme.primary,
                    ),
                    child: Text(
                      '$unplannedCount',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const PopupMenuDivider(),
          const PopupMenuItem<String>(
            value: 'reshuffle',
            child: Row(
              children: [
                Icon(Icons.shuffle, size: 20),
                SizedBox(width: 12),
                Text('Re-plan everything'),
              ],
            ),
          ),
          const PopupMenuItem<String>(
            value: 'clear',
            child: Row(
              children: [
                Icon(Icons.layers_clear_outlined, size: 20),
                SizedBox(width: 12),
                Text('Clear schedule'),
              ],
            ),
          ),
        ],
        tooltip: 'More',
        // Opens upward from the corner.
        position: PopupMenuPosition.over,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Icon(
            Icons.more_horiz,
            color: (isDark ? Palette.ink : Palette.mist).withValues(
              alpha: 0.75,
            ),
            size: 24,
          ),
        ),
      ),
    );
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  /// [voice] pre-fills the form from a spoken command.
  Future<void> _showAddTaskDialog({VoiceParseResult? voice}) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => TaskEditorDialog.create(
        initialDate: _selectedDate,
        initialTitle: voice?.taskName,
        initialDuration: voice?.durationMinutes,
        initialPriority: voice?.priority,
        initialDeadline: voice?.deadline,
        initialFixedStart: voice?.spokenAt,
        note: voice == null ? null : _voiceNote(voice),
        onCreate: (request) async {
          Navigator.of(dialogContext).pop();
          await _createTask(request);
        },
      ),
    );
  }

  /// Creates a task. A "do it at" time that clashes is not saved by the
  /// server; the user can then add it for the planner to place instead.
  Future<void> _createTask(TaskCreateRequest request) async {
    final store = context.read<TaskStore>();
    final created = await store.create(request);
    if (!mounted) return;
    final conflict = store.lastConflict;
    if (created == null && conflict != null) {
      final addAnyway = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('That time is taken'),
          content: Text(
            '$conflict You can add it anyway and let Saarthi pick a free '
            'time, or move it yourself from the timeline.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add without a time'),
            ),
          ],
        ),
      );
      if (addAnyway == true && mounted) {
        await _createTask(request.withoutFixedStart());
      }
      return;
    }
    if (created == null) {
      _snack(store.error ?? 'Could not create the task.');
      store.clearError();
      return;
    }
    final start = request.fixedStart;
    if (start == null) {
      await _placeNewTask(created.id, created.title);
      return;
    }
    // Booked by the server already: show it where it landed.
    await context.read<ScheduleSlotStore>().userChanged({created.id});
    if (!mounted) return;
    _snack(
      '"${created.title}" booked for '
      '${DateFormat('EEE h:mm a').format(start)}.',
    );
    if (!isSameDate(start, _selectedDate)) _onDateSelected(start);
  }

  /// A task added without a time gets one straight away.
  Future<void> _placeNewTask(String taskId, String title) =>
      _placeTask(taskId, title, isNew: true);

  /// Gives one task a time. The planner places only this task, around
  /// everything already planned, so nothing else moves (`/schedule/cpsat`
  /// with `task_ids`). The reply says where it went, with Change to pick
  /// another time, or says it didn't fit. [subject] names it in the reply
  /// ("The rest of “Essay”"); [isNew] words it for a task just added.
  Future<void> _placeTask(
    String taskId,
    String title, {
    bool isNew = false,
    String? subject,
  }) async {
    final name = subject ?? '“$title”';
    _snack('Finding a time for “$title”…');
    if (!await _ensureSleep()) {
      _snack(
        isNew
            ? '“$title” added. It gets a time once your sleep times are set.'
            : 'Saarthi needs your sleep times before it can place this.',
      );
      return;
    }
    if (!mounted) return;
    final slotStore = context.read<ScheduleSlotStore>();
    final taskStore = context.read<TaskStore>();
    final avatar = context.read<AvatarController>();
    avatar
      ..progress = -1
      ..mood = AvatarMood.thinking;
    // Quiet: the snackbar below reports this task; the banner would repeat it.
    final result = await slotStore.planDay(taskIds: [taskId], quiet: {taskId});
    avatar
      ..progress = null
      ..mood = AvatarMood.idle;
    if (!mounted) return;
    await taskStore.load();
    if (!mounted) return;
    slotStore.clearError();

    if (result == null || result.hadNothingToDo) {
      _snack(
        isNew
            ? '“$title” added. Tap ✨ on the timeline to find it a time.'
            : "Couldn't place $name right now. Try again in a moment.",
      );
      return;
    }
    final sessions = result.scheduled.where((a) => a.taskId == taskId).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    if (sessions.isEmpty) {
      avatar.react(AvatarMood.concerned, hold: const Duration(seconds: 3));
      _snackWithAction(
        isNew
            ? '“$title” added, but it doesn’t fit before its deadline.'
            : '$name doesn’t fit before its deadline.',
        label: 'Options',
        onPressed: () => _openTaskById(taskId),
      );
      return;
    }
    final first = sessions.first.start;
    if (sessions.any((a) => !a.onTime)) {
      avatar.react(AvatarMood.concerned, hold: const Duration(seconds: 3));
    }
    if (!isSameDate(first, _selectedDate)) _onDateSelected(first);
    // Not the user's plan yet: shown as a suggestion to keep or change.
    slotStore.propose({taskId});
    _enzoSays.dismiss();
    await _showProposals([taskId], result: result);
  }

  /// "Saarthi suggests": the times just placed for [taskIds], to keep or
  /// change. From [result] when the run is at hand, else from the latest
  /// sessions (a proposal reopened from the timeline or Today). Closing the
  /// sheet leaves them proposed; Today keeps asking.
  Future<void> _showProposals(
    List<String> taskIds, {
    CpsatResultDto? result,
  }) async {
    final slotStore = context.read<ScheduleSlotStore>();
    final taskStore = context.read<TaskStore>();
    final now = istNow();
    final proposals = <Proposal>[];
    for (final id in taskIds) {
      final assignments = [
        for (final a in result?.scheduled ?? const <CpsatAssignmentDto>[])
          if (a.taskId == id) a,
      ];
      final spans = result != null
          ? ([for (final a in assignments) SessionSpan(a.start, a.end)]
              ..sort((a, b) => a.start.compareTo(b.start)))
          : slotStore.latestSnapshot?.byTask[id]?.after(now).spans ??
                const <SessionSpan>[];
      if (spans.isEmpty) continue;
      final task = taskStore.byId(id);
      proposals.add(
        Proposal(
          taskId: id,
          title: task?.title ?? assignments.firstOrNull?.title ?? 'Task',
          sessions: spans,
          deadline: task?.deadline,
        ),
      );
    }
    if (proposals.isEmpty) {
      slotStore.settle(taskIds);
      return;
    }
    final answer = await ProposalSheet.show(context, proposals: proposals);
    if (!mounted) return;
    switch (answer) {
      case KeepAll():
        slotStore.settle(proposals.map((p) => p.taskId));
        context.read<AvatarController>().react(AvatarMood.starry);
        _snack(
          proposals.length == 1
              ? 'Kept “${proposals.single.title}”.'
              : 'Kept all ${proposals.length}.',
        );
      case ChangeOne(:final taskId):
        final p = proposals.firstWhere((p) => p.taskId == taskId);
        await _changeProposed(
          taskId,
          p.title,
          proposedAt: p.sessions.first.start,
        );
      case null:
        _snack('Still a suggestion. Keep or change it from Today.');
    }
  }

  /// Turning down a proposed time: Saarthi's other good times (the suggest
  /// route, for today and the proposed day), a time of the user's own
  /// (pinned), or no time for now (back to the planner, no penalty).
  Future<void> _changeProposed(
    String taskId,
    String title, {
    required DateTime proposedAt,
  }) async {
    final slotStore = context.read<ScheduleSlotStore>();
    final taskStore = context.read<TaskStore>();
    final now = istNow();
    Future<List<SlotSuggestionDto>> others() async {
      final days = await Future.wait([
        slotStore.suggestTimes(taskId),
        if (!isSameDate(proposedAt, now))
          slotStore.suggestTimes(
            taskId,
            from: DateTime(proposedAt.year, proposedAt.month, proposedAt.day),
          ),
      ]);
      final seen = <DateTime>{proposedAt};
      final picks =
          days
              .expand((d) => d)
              .where((s) => s.start.isAfter(now) && seen.add(s.start))
              .toList()
            ..sort((a, b) => b.score.compareTo(a.score));
      return picks.take(3).toList();
    }

    final choice = await MoveTaskSheet.show(
      context,
      title: title,
      now: now,
      mode: MoveSheetMode.proposal,
      loadSuggestions: others,
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case MoveToTime(:final start):
        try {
          await taskStore.moveTo(taskId, start);
        } on MoveConflict catch (e) {
          _snack('$e Pick another time.');
          return;
        } catch (e) {
          _snack('Could not move it: $e');
          return;
        }
        await slotStore.userChanged({taskId});
        if (!mounted) return;
        _snack('“$title” set for ${describeWhen(start)}.');
        if (!isSameDate(start, _selectedDate)) _onDateSelected(start);
      case LeaveUnplaced():
        // "Something came up": the reason with no penalty.
        if (!await taskStore.rescheduleWithReason(
          taskId,
          RescheduleReason.newTask,
        )) {
          if (!mounted) return;
          _snack(taskStore.error ?? 'That did not work.');
          taskStore.clearError();
          return;
        }
        await slotStore.userChanged({taskId});
        if (!mounted) return;
        _snack('“$title” is waiting without a time. It’s in Tasks.');
      case MoveWithReason():
        // Not offered for a proposal.
        break;
    }
  }

  // ── Needs attention ────────────────────────────────────────────────────────

  Future<void> _loadOnTrack() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_onTrackKey) ?? const [];
      if (mounted) setState(() => _onTrack = saved.toSet());
    } catch (_) {
      // Only a convenience: the pieces are simply asked about again.
    }
  }

  Future<void> _saveOnTrack() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Old answers are for sessions long past; keep the list short.
      final keep = _onTrack.toList();
      await prefs.setStringList(
        _onTrackKey,
        keep.length > 50 ? keep.sublist(keep.length - 50) : keep,
      );
    } catch (_) {}
  }

  /// A row's ×: hidden on this phone until its situation changes. Returns
  /// the Undo.
  Future<Future<void> Function()> _hideAttention(AttentionItem item) async {
    final hideKey = item.dismissKey;
    setState(() => _onTrack = {..._onTrack, hideKey});
    await _saveOnTrack();
    return () async {
      if (!mounted) return;
      setState(() => _onTrack = {..._onTrack}..remove(hideKey));
      await _saveOnTrack();
    };
  }

  /// On Today, Enzo says it was hidden, with Undo.
  Future<void> _dismissAttention(AttentionItem item) async {
    final undo = await _hideAttention(item);
    if (!mounted) return;
    _enzoSays.say(
      "Hidden. I'll bring it back if anything changes.",
      actionLabel: 'Undo',
      onAction: undo,
    );
  }

  /// One answer from "Needs attention". Each goes to the endpoint the backend
  /// already has for it; nothing here changes what the server does.
  Future<void> _onAttention(AttentionItem item, AttentionAction action) async {
    final task = item.task;
    switch (action) {
      case AttentionAction.keep:
        context.read<ScheduleSlotStore>().settle({task.id});
        _snack('Kept “${task.title}”.');
        return;
      case AttentionAction.changeTime:
        await _changeProposed(
          task.id,
          task.title,
          proposedAt: item.nextSession?.start ?? istNow(),
        );
        return;
      case AttentionAction.onTrack:
        setState(() => _onTrack = {..._onTrack, item.dismissKey});
        await _saveOnTrack();
        return;
      case AttentionAction.move:
        await _moveTask(task.id, task.title);
        return;
      case AttentionAction.findTime when item.kind == AttentionKind.pieceMissed:
        await _moveMissedSession(item);
        return;
      case AttentionAction.drop:
        await _abandonTask(task.id, task.title);
        return;
      default:
        break;
    }
    setState(() => _attentionBusy = item.key);
    try {
      switch (action) {
        case AttentionAction.done:
          final check = item.check;
          if (check != null) {
            // The check-in's own answer: the server completes the task.
            await _answerServer(check.id, task, NotificationAction.done);
          } else {
            await _runTaskAction(
              task.id,
              TaskAction.complete,
              title: task.title,
            );
          }
        case AttentionAction.partlyDone:
          await _partlyDone(item);
        case AttentionAction.moreTime:
          await _moreTime(item);
        case AttentionAction.newDeadline:
          await _newDeadline(task);
        case AttentionAction.findTime:
          await _placeTask(task.id, task.title);
        case AttentionAction.keep:
        case AttentionAction.changeTime:
        case AttentionAction.onTrack:
        case AttentionAction.move:
        case AttentionAction.drop:
          break;
      }
    } finally {
      if (mounted) setState(() => _attentionBusy = null);
    }
  }

  /// A missed session of a split task gets a new time of its own; the
  /// task's other sessions stay where they are (the user may still sit for
  /// those). Saarthi's best times are offered, trimmed to the session's
  /// length and kept before the deadline, or the user picks one.
  Future<void> _moveMissedSession(AttentionItem item) async {
    final task = item.task;
    final piece = item.piece!;
    final length = piece.end.difference(piece.start);
    final deadline = task.deadline;
    final slotStore = context.read<ScheduleSlotStore>();
    final now = istNow();

    Future<List<SlotSuggestionDto>> suggestions() async {
      final days = await Future.wait([
        for (var d = 0; d < 3; d++)
          slotStore.suggestTimes(
            task.id,
            from: d == 0 ? null : DateTime(now.year, now.month, now.day + d),
          ),
      ]);
      final seen = <DateTime>{};
      final picks = [
        for (final s in days.expand((d) => d))
          if (s.start.isAfter(now) &&
              (deadline == null || !s.start.add(length).isAfter(deadline)) &&
              seen.add(s.start))
            SlotSuggestionDto(
              start: s.start,
              end: s.start.add(length),
              score: s.score,
              energyLevel: s.energyLevel,
              reasoning: s.reasoning,
            ),
      ]..sort((a, b) => b.score.compareTo(a.score));
      return picks.take(3).toList();
    }

    final which = item.pieceCount == null
        ? 'this session'
        : 'session ${item.pieceIndex} of ${item.pieceCount}';
    final choice = await MoveTaskSheet.show(
      context,
      title: task.title,
      now: now,
      mode: MoveSheetMode.session,
      headline: 'New time for $which',
      loadSuggestions: suggestions,
    );
    if (choice is! MoveToTime || !mounted) return;
    final start = choice.start;
    if (start.isBefore(istNow().subtract(const Duration(minutes: 1)))) {
      _snack('That time has passed. Pick a later one.');
      return;
    }
    setState(() => _attentionBusy = item.key);
    final ok = await slotStore.moveSlot(
      slotId: piece.slotId,
      newStart: start,
      newEnd: start.add(length),
    );
    if (!mounted) return;
    setState(() => _attentionBusy = null);
    if (!ok) {
      _snack(slotStore.error ?? 'Could not move it.');
      slotStore.clearError();
      return;
    }
    final fmt = DateFormat('EEE h:mm a');
    final next = item.nextSession;
    _snack(
      'Moved $which to ${fmt.format(start)}.'
      '${next == null ? '' : ' The next one stays at ${fmt.format(next.start)}.'}',
    );
  }

  /// Some of it is done: asks what's left, records it (`partially_done` plus
  /// the new length) and places just the rest. A task already past its
  /// deadline is asked for a new one too, or the rest would land late again.
  Future<void> _partlyDone(AttentionItem item) async {
    final task = item.task;
    final minutes = await askRemainingMinutes(
      context,
      title: task.title,
      estimate: task.estimatedDuration,
      wholeTask: item.kind == AttentionKind.pieceEnded,
    );
    if (minutes == null || !mounted) return;
    final deadline = task.deadline;
    DateTime? newDeadline;
    if (deadline != null && deadline.isBefore(istNow())) {
      newDeadline = await _pickDeadline(
        help: 'It was due ${describeWhen(deadline)}. When is it due now?',
      );
      if (!mounted) return;
    }
    final taskStore = context.read<TaskStore>();
    var ok = await taskStore.markPartlyDone(task.id, minutes);
    if (ok && newDeadline != null) {
      ok = await taskStore.rescheduleDeadline(task.id, newDeadline);
    }
    if (!mounted) return;
    if (!ok) {
      _snack(taskStore.error ?? 'That did not work.');
      taskStore.clearError();
      return;
    }
    await _placeTask(
      task.id,
      task.title,
      subject: 'The rest of “${task.title}”',
    );
  }

  /// 30 more minutes through the check-in's own Snooze. The server stretches
  /// the session and re-plans every movable task around it, so the user is
  /// told first, and shown what moved after.
  Future<void> _moreTime(AttentionItem item) async {
    final check = item.check;
    if (check == null) return;
    final task = item.task;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('30 more minutes for “${task.title}”?'),
        content: const Text(
          'Saarthi makes the session longer and moves your other planned '
          "sessions out of the way. You'll see what moved.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Add 30 min'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    // On hold means paused; working on it again is in progress.
    if (task.status == TaskStatus.paused) {
      final taskStore = context.read<TaskStore>();
      if (!await taskStore.start(task.id)) {
        if (!mounted) return;
        _snack(taskStore.error ?? 'That did not work.');
        taskStore.clearError();
        return;
      }
      if (!mounted) return;
    }
    await _answerServer(check.id, task, NotificationAction.moreTime);
  }

  /// A new deadline, then a time before it. The server sends the task back
  /// to the planner without a penalty.
  Future<void> _newDeadline(TaskDto task) async {
    final deadline = await _pickDeadline(
      help: task.deadline == null
          ? null
          : 'It was due ${describeWhen(task.deadline!)}.',
    );
    if (deadline == null || !mounted) return;
    final taskStore = context.read<TaskStore>();
    if (!await taskStore.rescheduleDeadline(task.id, deadline)) {
      if (!mounted) return;
      _snack(taskStore.error ?? 'Could not change the deadline.');
      taskStore.clearError();
      return;
    }
    if (!mounted) return;
    await _placeTask(task.id, task.title);
  }

  /// A date, then a time; null if either is closed or the moment has passed.
  Future<DateTime?> _pickDeadline({String? help}) async {
    final now = istNow();
    final day = await showDatePicker(
      context: context,
      helpText: help ?? 'New deadline',
      initialDate: now.add(const Duration(days: 1)),
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (day == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      helpText: 'Due by',
      initialTime: const TimeOfDay(hour: 18, minute: 0),
    );
    if (time == null || !mounted) return null;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    if (!at.isAfter(now)) {
      _snack('That time has already passed. Pick a later one.');
      return null;
    }
    return at;
  }

  void _snackWithAction(
    String message, {
    required String label,
    required VoidCallback onPressed,
  }) {
    if (!mounted) return;
    _enzoSays.say(message, actionLabel: label, onAction: onPressed);
  }

  /// Every task in one place (replaces the old Unplanned sheet). Its
  /// buttons run through the same handlers as Today's.
  Future<void> _openTasks() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TasksScreen(
          onAttention: _onAttention,
          onPlanThese: (ids) => _planDay(taskIds: ids),
          onTaskTap: _openTaskById,
          onTaskLongPress: _editFromLongPress,
          dismissed: () => _onTrack,
          onDismiss: _hideAttention,
        ),
      ),
    );
  }

  /// The plan button: gives a time to the tasks waiting for one, and moves
  /// nothing else. With nothing waiting it offers the full re-plan instead.
  Future<void> _placeWaiting() async {
    final waiting = context.read<TaskStore>().unplanned.map((t) => t.id);
    if (waiting.isEmpty) {
      await _confirmReshuffle(nothingWaiting: true);
      return;
    }
    await _planDay(taskIds: waiting.toList());
  }

  /// The old "Plan my day": every unpinned session is placed again from
  /// scratch, so it asks first. What moved shows in the changes banner.
  Future<void> _confirmReshuffle({bool nothingWaiting = false}) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Re-plan everything?'),
        content: Text(
          '${nothingWaiting ? 'Every task already has a time. ' : ''}'
          'Saarthi will place all your sessions again from scratch. Times you '
          "picked yourself stay put; everything else may move. You'll see "
          'what changed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Re-plan'),
          ),
        ],
      ),
    );
    if (go == true && mounted) await _planDay();
  }

  /// Runs the planner: over [taskIds] only (nothing else moves), or over
  /// everything pending when null.
  Future<void> _planDay({List<String>? taskIds}) async {
    if (!await _ensureSleep() || !mounted) return;
    final slotStore = context.read<ScheduleSlotStore>();
    final planner = context.read<AvatarController>();
    // Enzo's screen shows a working bar while the planner runs.
    planner
      ..progress = -1
      ..mood = AvatarMood.thinking;
    // Placing the waiting tasks is reported right here; a full re-plan is
    // what the changes banner is for.
    final result = await slotStore.planDay(
      taskIds: taskIds,
      quiet: {...?taskIds},
    );
    planner
      ..progress = null
      ..mood = AvatarMood.idle;
    if (!mounted) return;

    // Task statuses change as a side effect of planning, so the task list has
    // to be refetched or the unplanned count goes stale.
    await context.read<TaskStore>().load();
    if (!mounted) return;

    if (result == null) {
      _snack(slotStore.error ?? 'Planning failed.');
      slotStore.clearError();
      return;
    }
    if (result.hadNothingToDo) {
      _snack(
        taskIds == null
            ? 'Nothing to plan — add a task first.'
            : 'Nothing is waiting for a time.',
      );
      return;
    }
    Telemetry.event('plan_day', {
      'placed': result.scheduled.length,
      'dropped': result.dropped.length,
    });
    final placed =
        'Placed ${result.scheduled.length} '
        'session${result.scheduled.length == 1 ? '' : 's'}.';
    final warnings = result.taskWarnings;
    final avatar = context.read<AvatarController>();
    if (result.dropped.isNotEmpty || warnings.isNotEmpty) {
      avatar.showEmote(
        AvatarEmote.exclaim,
        hold: const Duration(milliseconds: 1200),
      );
      Future<void>.delayed(const Duration(milliseconds: 1100), () {
        avatar.react(AvatarMood.concerned, hold: const Duration(seconds: 3));
      });
    } else if (result.scheduled.isNotEmpty) {
      // Everything fit: star-struck.
      avatar.react(AvatarMood.starry);
    }
    if (result.dropped.isNotEmpty || warnings.isNotEmpty) {
      // Never let a task the solver could not fit, or one it had to place past
      // its deadline, pass quietly.
      _enzoSays.say(
        result.dropped.isNotEmpty
            ? '$placed Could not fit: ${result.dropped.join(", ")}'
            : '$placed ${warnings.length} need'
                  '${warnings.length == 1 ? 's' : ''} attention.',
        actionLabel: warnings.isEmpty ? null : 'Details',
        onAction: warnings.isEmpty ? null : () => _showPlanWarnings(warnings),
      );
    } else if (taskIds == null) {
      _snack(placed);
    }
    // Placing waiting tasks touched nothing else: show where they went as a
    // suggestion to keep or change. A full re-plan is reported by the
    // changes banner instead.
    if (taskIds != null) {
      final placedIds = {for (final a in result.scheduled) a.taskId}.toList();
      if (placedIds.isNotEmpty) {
        slotStore.propose(placedIds);
        await _showProposals(placedIds, result: result);
        if (!mounted) return;
      }
    }
    if (result.scheduled.isNotEmpty) await _offerReminders();
  }

  /// The planner's notes on tasks it could not place fully, or only past
  /// their deadline (intents.md /PLAN: flag them, then show the day).
  Future<void> _showPlanWarnings(List<String> warnings) async {
    final openUnplanned = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Some tasks don't fit"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final w in warnings)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2, right: 8),
                      child: Icon(Icons.warning_amber_rounded, size: 18),
                    ),
                    Expanded(child: Text(w)),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            const Text(
              'Move a deadline, shorten a task, or drop one to make room.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('OK'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('See tasks'),
          ),
        ],
      ),
    );
    if (openUnplanned == true && mounted) await _openTasks();
  }

  /// Asks once whether to turn reminders on, right after the first plan: the
  /// moment a heads-up before each session obviously makes sense. iOS shows
  /// its own permission prompt only once, so asking at launch would waste it.
  Future<void> _offerReminders() async {
    final prefsStore = context.read<NotificationPrefsStore>();
    final notifications = context.read<NotificationService>();
    if (await prefsStore.permissionOffered() || !mounted) return;

    final wanted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Want a heads-up before each session?'),
        content: const Text(
          'Saarthi can remind you just before each session, check in when it '
          'ends, and warn you before deadlines. You can change this any time '
          'in Settings.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Turn on'),
          ),
        ],
      ),
    );
    await prefsStore.markPermissionOffered();
    if (wanted != true) return;
    if (!await notifications.requestPermission() && mounted) {
      _snack('Reminders are off. You can allow them in iOS Settings.');
    }
  }

  Future<void> _confirmClearSchedule() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear schedule?'),
        content: const Text(
          'This removes every scheduled block. Your tasks are kept, and you '
          'can plan again at any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final n = await context.read<ScheduleSlotStore>().clearAll();
    if (!mounted) return;
    await context.read<TaskStore>().load();
    if (mounted) _snack('Cleared $n block${n == 1 ? '' : 's'}.');
  }

  void _onSlotTap(ScheduledSlotDto slot) {
    if (context.read<ScheduleSlotStore>().isProposed(slot.taskId)) {
      _showProposals([slot.taskId]);
      return;
    }
    _openTaskActions(
      taskId: slot.taskId,
      title: slot.title,
      category: slot.category,
      status: slot.status,
      estimatedDuration: slot.estimatedDuration,
      subtitle: '${_hhmm(slot.start)}–${_hhmm(slot.end)}',
      slot: slot,
    );
  }

  /// Lists what moved since the user last looked; closing it counts as seen.
  Future<void> _showChanges({String? title, String? intro}) async {
    final store = context.read<ScheduleSlotStore>();
    final changes = store.changes;
    await PlanChangesSheet.show(
      context,
      changes: changes,
      title: title ?? 'What changed',
      intro: intro,
      onTaskTap: (c) => _openTaskById(c.taskId),
    );
    if (!mounted) return;
    store.acknowledgeChanges();
  }

  /// The task sheet for a task known only by id (from a change, say).
  Future<void> _openTaskById(String taskId) async {
    final task = context.read<TaskStore>().byId(taskId);
    if (task == null) return;
    final slot = context
        .read<ScheduleSlotStore>()
        .cachedSlotsForTask(taskId)
        .firstOrNull;
    await _openTaskActions(
      taskId: task.id,
      title: task.title,
      category: task.category,
      status: task.status,
      estimatedDuration: task.estimatedDuration,
      slot: slot,
    );
  }

  Future<void> _openTaskActions({
    required String taskId,
    required String title,
    required TaskCategory category,
    required TaskStatus status,
    required int estimatedDuration,
    String? subtitle,
    ScheduledSlotDto? slot,
  }) async {
    final action = await TaskActionSheet.show(
      context,
      title: title,
      category: category,
      status: status,
      subtitle: subtitle,
      estimatedDuration: estimatedDuration,
      slot: slot,
    );
    if (action == null || !mounted) return;
    await _runTaskAction(taskId, action, title: title);
  }

  /// Applies [action] to a task and reports the outcome. Shared by the action
  /// sheet and voice commands, so both go through the same store calls and say
  /// the same things.
  Future<void> _runTaskAction(
    String taskId,
    TaskAction action, {
    required String title,
  }) async {
    final taskStore = context.read<TaskStore>();
    final slotStore = context.read<ScheduleSlotStore>();

    bool ok;
    switch (action) {
      case TaskAction.start:
        ok = await taskStore.start(taskId);
      case TaskAction.complete:
        ok = await taskStore.complete(taskId);
      case TaskAction.postpone:
        await _moveTask(taskId, title, mode: MoveSheetMode.later);
        return;
      case TaskAction.skip:
        await _moveTask(taskId, title, mode: MoveSheetMode.notToday);
        return;
      case TaskAction.move:
        await _moveTask(taskId, title);
        return;
      case TaskAction.abandon:
        await _abandonTask(taskId, title);
        return;
      case TaskAction.remind:
        await _setReminder(taskId: taskId, title: title);
        return;
      case TaskAction.delete:
        ok = await taskStore.delete(taskId);
      case TaskAction.edit:
        await _showEditTaskDialog(taskId);
        return;
      case TaskAction.history:
        await _showTaskHistory(taskId, title);
        return;
    }

    if (!mounted) return;
    if (!ok) {
      _snack(taskStore.error ?? 'That did not work.');
      taskStore.clearError();
      return;
    }

    // A status change alters what the timeline should show (a completed block
    // renders struck through), and a delete removes its slots entirely.
    await slotStore.userChanged({taskId});
    if (!mounted) return;

    Telemetry.event('task_action', {'action': action.name});
    final avatar = context.read<AvatarController>();
    if (action == TaskAction.complete) {
      avatar.showEmote(
        AvatarEmote.check,
        hold: const Duration(milliseconds: 1100),
      );
      Future<void>.delayed(const Duration(milliseconds: 1000), () {
        avatar.react(AvatarMood.celebrate);
      });
    } else if (action == TaskAction.start) {
      // Let's focus.
      avatar.react(
        AvatarMood.serious,
        hold: const Duration(milliseconds: 2200),
      );
    }
    _snack(switch (action) {
      TaskAction.start => 'Started — the time is being tracked.',
      TaskAction.complete => 'Done.',
      TaskAction.delete => 'Task deleted.',
      // Unreachable: these return above, having reported their own outcome.
      TaskAction.skip ||
      TaskAction.postpone ||
      TaskAction.edit ||
      TaskAction.history ||
      TaskAction.move ||
      TaskAction.remind ||
      TaskAction.abandon => '',
    });
  }

  /// Long-press-and-drag on the timeline. The session is pinned where it was
  /// dropped, and the planner learns the user preferred that hour.
  Future<void> _onSlotDragged(ScheduledSlotDto slot, DateTime newStart) async {
    // The server accepts a drop in the past (found by scripts/sched_e2e.py,
    // 30 Nov), which would pin the session where it can never happen.
    if (newStart.isBefore(istNow().subtract(const Duration(minutes: 1)))) {
      _snack('That time has passed. Drop it later in the day.');
      return;
    }
    final slotStore = context.read<ScheduleSlotStore>();
    final ok = await slotStore.moveSlot(
      slotId: slot.slotId,
      newStart: newStart,
      newEnd: newStart.add(slot.end.difference(slot.start)),
    );
    if (!mounted) return;
    if (!ok) {
      _snack(slotStore.error ?? 'Could not move it.');
      slotStore.clearError();
      return;
    }
    _snack(
      'Moved ${slot.title} to ${DateFormat('EEE h:mm a').format(newStart)}.',
    );
  }

  /// Move a task: to a time the user picks (pinned), or back to the planner
  /// with a reason, which it then re-plans straight away.
  ///
  /// Later (Postpone) and Not today (Skip) open the same sheet with a
  /// different question; every path ends in `/tasks/{id}/reschedule`.
  Future<void> _moveTask(
    String taskId,
    String title, {
    MoveSheetMode mode = MoveSheetMode.move,
  }) async {
    final slotStore0 = context.read<ScheduleSlotStore>();
    final now = istNow();
    // The session being moved, if it is on a loaded day: Later compares the
    // planner's new time against it.
    final current = slotStore0
        .cachedSlotsForTask(taskId)
        .where((s) => s.end.isAfter(now))
        .firstOrNull;
    final choice = await MoveTaskSheet.show(
      context,
      title: title,
      now: now,
      mode: mode,
      loadSuggestions: () => slotStore0.suggestTimes(
        taskId,
        from: mode == MoveSheetMode.notToday
            ? DateTime(now.year, now.month, now.day + 1)
            : null,
      ),
    );
    if (choice == null || !mounted) return;
    final taskStore = context.read<TaskStore>();
    final slotStore = context.read<ScheduleSlotStore>();

    switch (choice) {
      case MoveToTime(:final start):
        try {
          await taskStore.moveTo(taskId, start);
        } on MoveConflict catch (e) {
          _snack('$e Pick another time.');
          return;
        } catch (e) {
          _snack('Could not move it: $e');
          return;
        }
        await slotStore.userChanged({taskId});
        if (!mounted) return;
        _snack('Moved to ${DateFormat('EEE d MMM, h:mm a').format(start)}.');
        if (!isSameDate(start, _selectedDate)) _onDateSelected(start);

      case LeaveUnplaced():
        // Only offered for a proposal (see _changeProposed).
        return;
      case MoveWithReason(:final reason):
        if (!await _ensureSleep() || !mounted) return;
        if (!await taskStore.rescheduleWithReason(taskId, reason)) {
          if (!mounted) return;
          _snack(taskStore.error ?? 'Could not move it.');
          taskStore.clearError();
          return;
        }
        // Quiet: the snackbar below says where it went.
        final result = await slotStore.planDay(
          taskIds: [taskId],
          quiet: {taskId},
        );
        if (!mounted) return;
        await taskStore.load();
        if (!mounted) return;
        final first = result?.scheduled
            .where((a) => a.taskId == taskId)
            .map((a) => a.start)
            .fold<DateTime?>(
              null,
              (m, t) => m == null || t.isBefore(m) ? t : m,
            );
        // The planner may well pick the same hour again (one reason is a
        // small signal). For "Later" that would look like nothing happened,
        // so offer later times; the reason has been recorded either way.
        if (mode == MoveSheetMode.later &&
            current != null &&
            first != null &&
            !first.isAfter(current.start)) {
          await _offerLaterTimes(
            taskId,
            title,
            keptAt: first,
            after: current.end,
          );
          return;
        }
        _snack(
          first != null
              ? 'New time: ${DateFormat('EEE h:mm a').format(first)}.'
              : "Couldn't find a free time yet — it's in Unplanned.",
        );
        if (first != null && !isSameDate(first, _selectedDate)) {
          _onDateSelected(first);
        }
    }
  }

  /// After "Later": the planner kept [keptAt]. Offers times after [after]
  /// (today's and tomorrow's suggestions, since the suggest route looks at one
  /// day per call) and pins the one picked.
  Future<void> _offerLaterTimes(
    String taskId,
    String title, {
    required DateTime keptAt,
    required DateTime after,
  }) async {
    final slotStore = context.read<ScheduleSlotStore>();
    final taskStore = context.read<TaskStore>();
    final tomorrow = DateTime(after.year, after.month, after.day + 1);
    Future<List<SlotSuggestionDto>> later() async {
      final days = await Future.wait([
        slotStore.suggestTimes(taskId, from: after),
        slotStore.suggestTimes(taskId, from: tomorrow),
      ]);
      final picks =
          days.expand((d) => d).where((s) => !s.start.isBefore(after)).toList()
            ..sort((a, b) => b.score.compareTo(a.score));
      return picks.take(3).toList();
    }

    final choice = await MoveTaskSheet.show(
      context,
      title: title,
      now: istNow(),
      mode: MoveSheetMode.pickLater,
      headline:
          'Saarthi still suggests ${DateFormat('EEE h:mm a').format(keptAt)}',
      loadSuggestions: later,
    );
    if (!mounted) return;
    if (choice is! MoveToTime) {
      _snack('Kept at ${DateFormat('EEE h:mm a').format(keptAt)}.');
      return;
    }
    try {
      await taskStore.moveTo(taskId, choice.start);
    } on MoveConflict catch (e) {
      _snack('$e Pick another time.');
      return;
    } catch (e) {
      _snack('Could not move it: $e');
      return;
    }
    await slotStore.userChanged({taskId});
    if (!mounted) return;
    _snack('Moved to ${DateFormat('EEE d MMM, h:mm a').format(choice.start)}.');
    if (!isSameDate(choice.start, _selectedDate)) _onDateSelected(choice.start);
  }

  /// Drop a task. Within 15 minutes of adding it the server asks whether it
  /// was a mistake (a mistake is simply removed; otherwise the planner learns
  /// from it).
  Future<void> _abandonTask(String taskId, String title) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Drop “$title”?'),
        content: const Text(
          "It comes off your plan. Saarthi notes when it was planned, so it "
          "gets better at picking times you'll actually use.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Drop it'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final taskStore = context.read<TaskStore>();
    try {
      final question = await taskStore.abandon(taskId);
      if (question != null) {
        if (!mounted) return;
        final mistaken = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(question),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('No, I just won\'t do it'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Yes, a mistake'),
              ),
            ],
          ),
        );
        if (mistaken == null) return;
        await taskStore.abandon(taskId, mistaken: mistaken);
      }
    } catch (_) {
      if (!mounted) return;
      _snack(taskStore.error ?? 'Could not drop it.');
      taskStore.clearError();
      return;
    }
    if (!mounted) return;
    context.read<AvatarController>().react(
      AvatarMood.sad,
      hold: const Duration(seconds: 2),
    );
    await context.read<ScheduleSlotStore>().userChanged({taskId});
    _snack('Dropped “$title”.');
  }

  /// Fetches and shows one task's history.
  ///
  /// Fetched on open rather than kept in the store: it is read for a single
  /// task at a time, and caching it would mean invalidating on every
  /// transition for no gain.
  Future<void> _showTaskHistory(String taskId, String title) async {
    final taskStore = context.read<TaskStore>();
    final List<TaskEventDto> events;
    try {
      events = await taskStore.history(taskId);
    } catch (_) {
      if (!mounted) return;
      _snack('Could not load the history for this task.');
      return;
    }
    if (!mounted) return;
    await TaskHistorySheet.show(context, title: title, events: events);
  }

  /// Long-press route into the editor.
  ///
  /// The haptic lives here rather than in [_showEditTaskDialog] because only
  /// this path needs it: a long-press changes nothing on screen until the
  /// dialog appears, so without the tap-back a press that failed to register
  /// feels identical to one that worked. Choosing "Edit task" from the action
  /// sheet is already its own confirmation.
  Future<void> _editFromLongPress(String taskId) async {
    unawaited(HapticFeedback.mediumImpact());
    await _showEditTaskDialog(taskId);
  }

  /// Opens the editor for an existing task and applies whatever changed.
  ///
  /// [deadline] pre-sets a new deadline, so saving sends it as a change.
  Future<void> _showEditTaskDialog(
    String taskId, {
    DateTime? deadline,
    String? note,
  }) async {
    final taskStore = context.read<TaskStore>();
    final task = taskStore.tasks.where((t) => t.id == taskId).firstOrNull;
    if (task == null) {
      _snack('That task is no longer available.');
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => TaskEditorDialog.edit(
        task: task,
        initialDeadline: deadline,
        note: note,
        onUpdate: (request) async {
          Navigator.of(dialogContext).pop();
          // The dialog sends only changed fields, so an untouched form arrives
          // empty — worth saying so rather than firing a pointless request the
          // backend would reject with a 422.
          if (request.isEmpty) {
            _snack('Nothing changed.');
            return;
          }
          final ok = await taskStore.update(task.id, request);
          if (!mounted) return;
          if (!ok) {
            _snack(taskStore.error ?? 'Could not save those changes.');
            taskStore.clearError();
            return;
          }
          // Changing the length, deadline, energy or category of a planned
          // task sends it back to the planner (intents.md /MODIFY), so its
          // block is gone until it is planned again.
          final slotStore = context.read<ScheduleSlotStore>();
          await slotStore.userChanged({task.id});
          if (!mounted) return;
          final after = taskStore.byId(task.id);
          final unplanned =
              task.hasActiveSlot == true && after?.hasActiveSlot == false;
          if (!unplanned) {
            _snack('Task updated.');
            return;
          }
          _enzoSays.say(
            'Updated. It needs a new time now.',
            actionLabel: 'Plan it',
            onAction: () async {
              if (!await _ensureSleep() || !mounted) return;
              final r = await slotStore.planDay(
                taskIds: [task.id],
                quiet: {task.id},
              );
              if (!mounted) return;
              await taskStore.load();
              final first = r?.scheduled
                  .where((a) => a.taskId == task.id)
                  .map((a) => a.start)
                  .fold<DateTime?>(
                    null,
                    (m, t) => m == null || t.isBefore(m) ? t : m,
                  );
              if (!mounted) return;
              _snack(
                first == null
                    ? "No free time before its deadline — it's in Unplanned."
                    : 'New time: ${DateFormat('EEE h:mm a').format(first)}.',
              );
            },
          );
        },
      ),
    );
  }

  // ── Voice ──────────────────────────────────────────────────────────────────

  /// Listens for a command, reads back what was understood, and opens the
  /// matching confirm step. Nothing changes until the user accepts it there,
  /// and every change goes through the same path as doing it by hand.
  Future<void> _startVoice() async {
    final result = await VoiceSheet.show(context);
    if (result == null || !mounted) return;

    // Spoken while the confirm step opens, so the user hears what was
    // understood as they look at it.
    unawaited(context.read<SpeechService>().speak(result.reply));

    switch (result.intent) {
      case VoiceIntent.addTask:
        await _showAddTaskDialog(voice: result);
      case VoiceIntent.rescheduleTask:
        final taskId = await _chooseVoiceMatch(result, 'Move which task?');
        if (taskId == null || !mounted) return;
        await _showEditTaskDialog(
          taskId,
          deadline: result.deadline,
          note: _voiceNote(result),
        );
      case VoiceIntent.deleteTask:
        await _confirmVoiceAction(result, TaskAction.delete, 'Delete');
      case VoiceIntent.completeTask:
        await _confirmVoiceAction(result, TaskAction.complete, 'Mark as done');
      case VoiceIntent.showTasks:
        final now = DateTime.now();
        final day = result.day ?? DateTime(now.year, now.month, now.day);
        await _pageController.animateToPage(
          1,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
        if (mounted) _onDateSelected(day);
      case VoiceIntent.unknown:
        // The sheet stays open for these; nothing reaches here.
        break;
    }
  }

  /// The task a command refers to. Goes straight to an exact or only match,
  /// otherwise asks: "task 7" also scores Task 27 and Task 37 highly, and
  /// guessing wrong would act on the wrong task.
  Future<String?> _chooseVoiceMatch(
    VoiceParseResult result,
    String question,
  ) async {
    final matches = result.matches;
    if (matches.isEmpty) return null;
    if (matches.length == 1 || matches.first.score >= 1.0) {
      return matches.first.taskId;
    }
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(question),
        children: [
          for (final m in matches)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, m.taskId),
              child: Text(m.title),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  /// Delete and complete always end on a dialog naming the task, however
  /// confident the match: a misheard name must never act on its own.
  Future<void> _confirmVoiceAction(
    VoiceParseResult result,
    TaskAction action,
    String verb,
  ) async {
    final taskId = await _chooseVoiceMatch(result, '$verb which task?');
    if (taskId == null || !mounted) return;
    final title = result.matches.firstWhere((m) => m.taskId == taskId).title;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('$verb “$title”?'),
        content: Text('Heard: “${result.rawText}”'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(verb),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runTaskAction(taskId, action, title: title);
  }

  /// What the confirm step shows about the command. A start time the user
  /// named pre-fills "Do it at a set time", which the server books as is.
  String _voiceNote(VoiceParseResult result) {
    final note = StringBuffer('Heard: “${result.rawText}”');
    final start = result.spokenAt;
    if (start != null && start.isAfter(istNow())) {
      note.write(
        '\nBooked for ${DateFormat('EEE d MMM, h:mm a').format(start)}, '
        'as you said. Switch off "Do it at a set time" to let Saarthi pick.',
      );
    }
    return note.toString();
  }

  // ── Reminders ──────────────────────────────────────────────────────────────

  /// Runs what a reminder's tap or button asked for, through the same paths
  /// as doing it by hand: buttons go through [_runTaskAction], a plain tap
  /// opens whatever the reminder was about.
  Future<void> _onNotificationTap(NotificationTap tap) async {
    final target = tap.target;

    // Reminders about the day rather than one task.
    switch (target.kind) {
      case NotificationKind.morningBriefing:
        _goToPage(1);
        return;
      case NotificationKind.eveningWrapUp:
        _goToPage(1);
        _onDateSelected(_selectedDate.add(const Duration(days: 1)));
        return;
      case NotificationKind.weeklyRecap:
        _goToPage(2);
        return;
      default:
        break;
    }

    final taskId = target.taskId;
    // The safety net, come-back and test notifications only needed the app open.
    if (taskId == null) return;

    final taskStore = context.read<TaskStore>();
    var task = taskStore.byId(taskId);
    if (task == null) {
      // A cold start from a reminder can beat the first task load.
      await taskStore.load();
      if (!mounted) return;
      task = taskStore.byId(taskId);
    }
    if (task == null) {
      _snack('That task no longer exists.');
      return;
    }

    // A server reminder's buttons answer the server, which then does the work
    // (done completes the task, snooze brings the reminder back in an hour).
    final serverId = target.serverId;
    if (serverId != null && tap.action != null) {
      await _answerServer(serverId, task, tap.action!);
      return;
    }

    // The session check-in stands in for the server's completion check: its
    // buttons answer that check when there is one, so "need more time"
    // stretches the task on the server and re-plans around it.
    if (target.kind == NotificationKind.checkIn &&
        (tap.action == NotificationAction.done ||
            tap.action == NotificationAction.moreTime)) {
      final check = await context.read<NotificationInboxStore>().openCheckFor(
        task.id,
      );
      if (!mounted) return;
      if (check != null) {
        await _answerServer(check.id, task, tap.action!);
        return;
      }
    }

    final snooze = context.read<NotificationPrefsStore>().prefs.snoozeMinutes;
    switch (tap.action) {
      case NotificationAction.start:
        await _runTaskAction(task.id, TaskAction.start, title: task.title);
      case NotificationAction.done:
        await _runTaskAction(task.id, TaskAction.complete, title: task.title);
      case NotificationAction.skip:
        await _runTaskAction(task.id, TaskAction.skip, title: task.title);
      case NotificationAction.move:
        await _runTaskAction(task.id, TaskAction.move, title: task.title);
      case NotificationAction.snooze:
        await _snoozeReminder(
          task,
          target.slotId,
          after: Duration(minutes: snooze),
          title: 'Time for ${task.title}',
          body: 'You snoozed this $snooze minutes ago.',
          actions: const [NotificationAction.start, NotificationAction.snooze],
          confirmation: 'Snoozed for $snooze minutes.',
        );
      case NotificationAction.moreTime:
        await _snoozeReminder(
          task,
          target.slotId,
          after: const Duration(minutes: 30),
          title: 'Done with ${task.title}?',
          body: 'You asked for more time 30 minutes ago.',
          actions: const [
            NotificationAction.done,
            NotificationAction.moreTime,
            NotificationAction.skip,
          ],
          confirmation: "I'll check in again in 30 minutes.",
        );
      case null:
        await _openFromReminder(target.kind, task);
    }
  }

  /// Sends a notification button to the server as its answer.
  Future<void> _answerServer(
    String serverId,
    TaskDto task,
    NotificationAction action,
  ) async {
    final answer = switch (action) {
      NotificationAction.done => 'done',
      NotificationAction.snooze || NotificationAction.moreTime => 'snooze',
      _ => null,
    };
    if (answer == null) return;
    final inbox = context.read<NotificationInboxStore>();
    // Answering needs the row the server knows; a stale id (already answered
    // elsewhere) simply fails and says so.
    final row =
        inbox.due.where((n) => n.id == serverId).firstOrNull ??
        ServerNotificationDto(
          id: serverId,
          kind: ServerNotificationKind.unknown,
          title: task.title,
          dueAt: istNow(),
          status: ServerNotificationStatus.pending,
        );
    final ok = await inbox.respond(row, answer);
    if (!mounted) return;
    if (!ok) {
      _snack(inbox.error ?? 'That did not work.');
      return;
    }
    final slotStore = context.read<ScheduleSlotStore>();
    await Future.wait([context.read<TaskStore>().load(), slotStore.refresh()]);
    // More time re-plans everything movable around the longer session.
    await slotStore.checkForChanges(refreshDays: false);
    if (!mounted) return;
    if (action == NotificationAction.done) {
      context.read<AvatarController>().react(AvatarMood.celebrate);
    }
    final others = slotStore.changes.where((c) => c.taskId != task.id);
    if (answer == 'snooze' &&
        row.kind == ServerNotificationKind.completionCheck &&
        others.isNotEmpty) {
      await _showChanges(
        title: 'Added 30 more minutes',
        intro:
            'Saarthi re-planned your other sessions around ${task.title}. '
            "Here's what moved.",
      );
      return;
    }
    _snack(switch ((action, row.kind)) {
      (NotificationAction.done, _) => 'Done. Nice work.',
      (_, ServerNotificationKind.completionCheck) ||
      (
        NotificationAction.moreTime,
        _,
      ) => 'Added 30 more minutes and re-planned around it.',
      _ => "I'll remind you again in an hour.",
    });
  }

  /// "Remind me…" for a task, or free-standing (no [taskId]). The server
  /// keeps it; the sync then schedules it on the phone like any other.
  Future<void> _setReminder({String? taskId, String? title}) async {
    final request = await ReminderDialog.show(
      context,
      now: istNow(),
      initialTitle: title,
    );
    if (request == null || !mounted) return;
    try {
      await context.read<NotificationRepository>().createReminder(
        title: request.title,
        dueAt: request.at,
        taskId: taskId,
      );
    } catch (e) {
      _snack('Could not set the reminder.');
      return;
    }
    if (!mounted) return;
    unawaited(context.read<NotificationSync>().syncNow());
    _snack("I'll remind you ${DateFormat('EEE h:mm a').format(request.at)}.");
  }

  Future<void> _openInbox() async {
    await context.read<NotificationInboxStore>().load();
    if (!mounted) return;
    await NotificationInboxSheet.show(
      context,
      onNewReminder: () {
        Navigator.pop(context);
        _setReminder();
      },
      onAnswered: () async {
        final slotStore = context.read<ScheduleSlotStore>();
        await Future.wait([
          context.read<TaskStore>().load(),
          slotStore.refresh(),
        ]);
        // A snoozed check re-plans around it; the banner then says what moved.
        await slotStore.checkForChanges(refreshDays: false);
      },
    );
  }

  void _goToPage(int page) {
    if (!_pageController.hasClients) return;
    _pageController.animateToPage(
      page,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _openFromReminder(NotificationKind kind, TaskDto task) async {
    switch (kind) {
      case NotificationKind.deadlinePassed:
        await _showEditTaskDialog(task.id);
      case NotificationKind.dueSoon || NotificationKind.server
          when task.needsPlanning:
        await _openTasks();
      default:
        await _openTaskActions(
          taskId: task.id,
          title: task.title,
          category: task.category,
          status: task.status,
          estimatedDuration: task.estimatedDuration,
        );
    }
  }

  Future<void> _snoozeReminder(
    TaskDto task,
    String? slotId, {
    required Duration after,
    required String title,
    required String body,
    required List<NotificationAction> actions,
    required String confirmation,
  }) async {
    await context.read<NotificationService>().schedule(
      snoozedReminder(
        taskId: task.id,
        slotId: slotId,
        title: title,
        body: body,
        now: istNow(),
        after: after,
        actions: actions,
      ),
    );
    if (mounted) _snack(confirmation);
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          email: FirebaseAuth.instance.currentUser?.email,
          onSignOut: _signOut,
          onEditFixedSchedule: _openFixedScheduleEditor,
          onEditSleep: () => SleepSheet.show(context),
          onOpenCalendar: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const CalendarSettingsScreen(),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _signOut() async {
    final navigator = Navigator.of(context);
    final taskStore = context.read<TaskStore>();
    final slotStore = context.read<ScheduleSlotStore>();
    final commitmentStore = context.read<CommitmentStore>();
    final profileStore = context.read<BehaviorProfileStore>();
    final inbox = context.read<NotificationInboxStore>();
    final chat = context.read<AssistantChat>();

    await AuthService().signOut();

    // Clearing is not optional. The old local keys were not namespaced by user
    // and sign-out left them in place, so the next person to sign in on this
    // device inherited the previous user's tasks, name and completed
    // onboarding flag. Server data is per-user now, but the in-memory stores
    // and the cached profile still have to be emptied.
    taskStore.clear();
    slotStore.clear();
    commitmentStore.clear();
    profileStore.clear();
    inbox.clear();
    chat.clear();
    await UserProfileStore().clear();

    if (!mounted) return;
    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const SplashScreen()),
      (route) => false,
    );
  }

  void _openFixedScheduleEditor() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Edit Fixed Weekly Schedule')),
          body: const WeeklySetupPage(),
        ),
      ),
    );
  }

  Future<void> _showDatePicker() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (selected != null) _onDateSelected(selected);
  }

  static String _hhmm(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Both ends of the timeline fade out: content is masked from clear to fully
/// visible over [top] at the top and back to clear over [bottom] at the
/// bottom, and each faded strip is lightly blurred, so what scrolls past the
/// header or down behind Enzo and the corner buttons softens and vanishes
/// rather than ending on a line.
class _FadeEdges extends StatelessWidget {
  const _FadeEdges({required this.child});

  final Widget child;

  static const double top = 40;

  /// Longer: the bottom edge sits under Enzo and the corner buttons.
  static const double bottom = 72;

  @override
  Widget build(BuildContext context) {
    Widget blur(double height) => IgnorePointer(
      child: ClipRect(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3),
          child: SizedBox(height: height, width: double.infinity),
        ),
      ),
    );
    return Stack(
      children: [
        Positioned.fill(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) {
              final h = rect.height <= 0 ? 1.0 : rect.height;
              final a = (top / h).clamp(0.0, 0.5);
              final b = (1 - bottom / h).clamp(0.5, 1.0);
              return LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: const [
                  Color(0x00000000),
                  Color(0xFF000000),
                  Color(0xFF000000),
                  Color(0x00000000),
                ],
                stops: [0, a, b, 1],
              ).createShader(rect);
            },
            child: child,
          ),
        ),
        // A light blur over the outer half of each faded strip.
        Positioned(top: 0, left: 0, right: 0, child: blur(top / 2)),
        Positioned(bottom: 0, left: 0, right: 0, child: blur(bottom / 2)),
      ],
    );
  }
}

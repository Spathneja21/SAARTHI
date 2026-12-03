import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/models/user_profile.dart';
import '../../core/data/stores/commitment_store.dart';
import '../../core/data/stores/user_profile_store.dart';
import '../../core/services/auth_service.dart';
import '../../shared/widgets/page_dots.dart';
import '../avatar/saarthi_avatar.dart';
import 'onboarding_complete_screen.dart';
import 'pages/intro_page.dart';
import 'pages/name_page.dart';
import 'pages/start_page.dart';
import 'pages/weekly_setup_page.dart';
import 'widgets/enzo_stage.dart';

class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({super.key});

  /// Shared with the "All set" screen, so Enzo flies across to it.
  static const enzoHeroTag = 'onboarding-enzo';

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  // Pages that carry no required input move on by themselves, after enough
  // time to read them, so nobody has to tap through; a tap still skips ahead.
  // The intro's wait starts once its words have finished typing (see
  // [_introTyped]); the "get started" page's starts when it opens.
  static const Map<int, Duration> _autoAdvanceDelays = {
    1: Duration(milliseconds: 2800),
    2: Duration(milliseconds: 3200),
  };
  static const Duration _pageTransitionDuration = Duration(milliseconds: 450);
  static const Curve _pageTransitionCurve = Curves.easeInOutCubic;

  final PageController _controller = PageController();
  final TextEditingController _nameController = TextEditingController();
  final UserProfileStore _profileStore = UserProfileStore();
  int _pageIndex = 0;
  Timer? _autoAdvanceTimer;

  // Onboarding's own Enzo. Not the app-wide controller, so the moods played
  // here don't carry over onto Home's.
  final AvatarController _enzo = AvatarController(mood: AvatarMood.curious);
  EnzoSpot _enzoSpot = EnzoSpot.offstage;
  Timer? _peekTimer;

  /// Bumped whenever Enzo is given a new script, so a step still waiting from
  /// an older one (the user swiped on mid-introduction) quietly gives up.
  int _enzoScript = 0;

  @override
  void initState() {
    super.initState();
    // Commitments come from the shared store rather than a second instance of
    // it. The old code created its own ScheduleStore here and agreed with the
    // home screen only because both read the same SharedPreferences key.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<CommitmentStore>().load();
    });
    // A moment after the page opens, Enzo peeks in to watch the name go in.
    _peekTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted && _pageIndex == 0) _stageEnzo(0);
    });
  }

  @override
  void dispose() {
    _autoAdvanceTimer?.cancel();
    _peekTimer?.cancel();
    _controller.dispose();
    _nameController.dispose();
    _enzo.dispose();
    super.dispose();
  }

  /// Puts Enzo where [page] wants him, with that page's mood and gaze.
  void _stageEnzo(int page) {
    final script = ++_enzoScript;
    switch (page) {
      case 0:
        _enzo
          ..mood = AvatarMood.curious
          // Down and to the left: at the name field.
          ..gaze = const Offset(-0.7, 0.6);
        setState(() => _enzoSpot = EnzoSpot.peek);
      case 1:
        _introduce(script);
      case 2:
        _enzo
          ..mood = AvatarMood.cheerful
          ..gaze = const Offset(-0.6, 0.6);
        setState(() => _enzoSpot = EnzoSpot.corner);
      default:
        _enzo
          ..mood = AvatarMood.idle
          ..gaze = null;
        setState(() => _enzoSpot = EnzoSpot.corner);
    }
  }

  /// The introduction: from his peek, Enzo spots the user, hops into the
  /// middle, brightens and nods while the page says who he is.
  Future<void> _introduce(int script) async {
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (_enzoSpot == EnzoSpot.offstage) {
      setState(() => _enzoSpot = EnzoSpot.peek);
    }
    _enzo.gaze = Offset.zero; // straight at the user
    if (!reduce) {
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (!mounted || script != _enzoScript) return;
    }
    setState(() => _enzoSpot = EnzoSpot.centre);
    _enzo.mood = AvatarMood.happy;
    if (!reduce) {
      await Future<void>.delayed(const Duration(milliseconds: 320));
      if (!mounted || script != _enzoScript) return;
    }
    _enzo.nod();
  }

  void _scheduleAutoAdvance() {
    _autoAdvanceTimer?.cancel();
    // The intro waits for its typing to finish instead ([_introTyped]),
    // unless that already happened while the page slid in (Reduce Motion
    // shows the words at once).
    if (_pageIndex == 1 && !_introDone) return;
    _startAutoAdvance();
  }

  /// True once the intro's words have all appeared.
  bool _introDone = false;

  /// The intro has finished typing: give it time to be read, then move on.
  void _introTyped() {
    _introDone = true;
    if (!mounted || _pageIndex != 1) return;
    _autoAdvanceTimer?.cancel();
    _startAutoAdvance();
  }

  void _startAutoAdvance() {
    final delay = _autoAdvanceDelays[_pageIndex];
    if (delay == null) {
      return;
    }
    _autoAdvanceTimer = Timer(delay, () {
      if (mounted && _pageIndex < 3) {
        _goNext();
      }
    });
  }

  void _handleNameSubmitted(String _) {
    _goNext();
  }

  void _goNext() {
    if (_pageIndex == 0 && _nameController.text.trim().isEmpty) {
      _enzo.shake();
      _showMessage('Please enter your name to continue.');
      return;
    }

    if (_pageIndex < 3) {
      _autoAdvanceTimer?.cancel();
      FocusManager.instance.primaryFocus?.unfocus();
      _controller.nextPage(
        duration: _pageTransitionDuration,
        curve: _pageTransitionCurve,
      );
    }
  }

  Future<void> _finishOnboarding() async {
    final name = _nameController.text.trim();

    if (name.isEmpty) {
      _showMessage('Please enter your name.');
      _controller.animateToPage(
        0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
      );
      return;
    }

    // The scheduler needs some shape of a week to work around, otherwise every
    // hour looks equally free and the plan is meaningless.
    if (!context.read<CommitmentStore>().hasAny) {
      _enzo.react(AvatarMood.concerned);
      _showMessage('Please add at least one fixed weekly slot.');
      return;
    }

    final profile = UserProfile(
      name: name,
      primaryTask: '',
      isOnboardingComplete: true,
    );
    await _profileStore.save(profile);
    // Onto the account as well as this device. The local copy is only a cache
    // — it is wiped on sign-out — so this is the write that means the user is
    // never asked for their name a second time.
    await AuthService().updateDisplayName(name);
    if (!mounted) {
      return;
    }

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => OnboardingCompleteScreen(profile: profile),
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _blended(int index, Widget child) {
    return AnimatedBuilder(
      animation: _controller,
      child: child,
      builder: (context, child) {
        var page = _pageIndex.toDouble();
        if (_controller.hasClients && _controller.position.haveDimensions) {
          page = _controller.page ?? page;
        }
        final delta = (page - index).clamp(-1.0, 1.0);
        final opacity = (1 - delta.abs()).clamp(0.0, 1.0);
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(delta * 32, 0),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // The information pages can be tapped through rather than waited out.
    final tapToAdvance = _autoAdvanceDelays.containsKey(_pageIndex);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 16),
            PageDots(current: _pageIndex, count: 4),
            const SizedBox(height: 12),
            Expanded(
              child: Stack(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: tapToAdvance ? _goNext : null,
                    child: PageView(
                      controller: _controller,
                      onPageChanged: (value) {
                        // Swiping off the name page must not leave its
                        // keyboard up over the pages that follow.
                        if (value != 0) {
                          FocusManager.instance.primaryFocus?.unfocus();
                        }
                        _peekTimer?.cancel();
                        setState(() {
                          _pageIndex = value;
                        });
                        _stageEnzo(value);
                        _scheduleAutoAdvance();
                      },
                      children: [
                        _blended(
                          0,
                          NamePage(
                            controller: _nameController,
                            onSubmitted: _handleNameSubmitted,
                          ),
                        ),
                        _blended(
                          1,
                          IntroPage(
                            nameListenable: _nameController,
                            onTyped: _introTyped,
                          ),
                        ),
                        _blended(2, const StartPage()),
                        _blended(
                          3,
                          WeeklySetupPage(
                            onFinish: _finishOnboarding,
                            // Keeps the title's first line clear of Enzo in
                            // the corner.
                            titleEndInset: 64,
                            onSlotAdded: () {
                              _enzo
                                ..nod()
                                ..showEmote(AvatarEmote.check);
                            },
                            onSlotFailed: _enzo.shake,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned.fill(
                    child: EnzoStage(
                      spot: _enzoSpot,
                      controller: _enzo,
                      heroTag: OnboardingFlow.enzoHeroTag,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

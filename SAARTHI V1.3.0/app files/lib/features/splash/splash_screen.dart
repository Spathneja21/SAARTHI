import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/models/user_profile.dart';
import '../../core/data/stores/commitment_store.dart';
import '../../core/data/stores/user_profile_store.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/deep_links.dart';
import '../../shared/widgets/instant_page_route.dart';
import '../../shared/widgets/pattern_background.dart';
import '../assistant/assistant_screen.dart';
import '../auth/login_screen.dart';
import '../avatar/saarthi_avatar.dart';
import '../home/home_screen.dart';
import '../onboarding/name_capture_screen.dart';
import '../onboarding/onboarding_flow.dart';
import 'splash_reader.dart';

/// The launch screen: Enzo reads the words Saarthi stands for and lands on
/// SAARTHI (see [ReaderScene]) while the account loads; then on to wherever
/// this user belongs.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, this.currentUser});

  /// Who is signed in. Defaults to Firebase's answer; tests pass their own,
  /// so the splash can be shown without a Firebase app.
  @visibleForTesting
  final User? Function()? currentUser;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  final UserProfileStore _profileStore = UserProfileStore();

  /// Runs the whole scene, in [ReaderTimeline] seconds.
  late final AnimationController _scene = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (ReaderTimeline.total * 1000).round()),
  );

  /// Enzo, awake and looking up at the words.
  final AvatarController _enzo = AvatarController()..gaze = _readingGaze;

  /// Straight up, from the bottom centre to the middle line.
  static const _readingGaze = Offset(0, -0.8);

  // Each fires once as its time passes.
  bool _surprised = false, _brightened = false, _nodded = false;

  /// The scene has played out (or, with Reduce Motion, its short hold has).
  bool _sequenceDone = false;
  Timer? _reducedHold;

  /// Fades the scene out before opening straight onto the chat.
  late final AnimationController _exit = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  bool _readyToNavigate = false;
  bool _navigated = false;
  User? _pendingUser;
  UserProfile? _pendingProfile;

  @override
  void initState() {
    super.initState();
    _scene
      ..addListener(_tick)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _sequenceFinished();
      });
    _loadAuthState().then((_) {
      _maybeOpenChat();
      _finishWhenReady();
    });
    // The widget's link can arrive a moment after the app starts.
    PendingChat.changes.addListener(_maybeOpenChat);
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      // Reduce Motion: the last moment, SAARTHI chosen, for a short hold.
      _enzo
        ..gaze = null
        ..mood = AvatarMood.happy;
      _reducedHold = Timer(
        const Duration(milliseconds: 1200),
        _sequenceFinished,
      );
    } else {
      _scene.forward();
    }
  }

  /// Enzo's eyes follow the words, a small flick for each one; the double
  /// take when he realises he's passed SAARTHI; then pleased.
  void _tick() {
    final t = _scene.value * ReaderTimeline.total;
    if (t < ReaderTimeline.happy) {
      final scroll = ReaderTimeline.scrollAt(t);
      final flick = (scroll - scroll.floorToDouble() - 0.5) * 0.12;
      _enzo.gaze = _readingGaze + Offset(flick, 0);
    }
    if (!_surprised && t >= ReaderTimeline.surprised) {
      _surprised = true;
      _enzo
        ..mood = AvatarMood.surprised
        ..showEmote(
          AvatarEmote.exclaim,
          hold: const Duration(milliseconds: 600),
        );
    }
    if (!_brightened && t >= ReaderTimeline.happy) {
      _brightened = true;
      _enzo
        ..mood = AvatarMood.happy
        ..gaze = null;
    }
    if (!_nodded && t >= ReaderTimeline.nod) {
      _nodded = true;
      _enzo.nod();
    }
  }

  void _sequenceFinished() {
    _sequenceDone = true;
    _finishWhenReady();
  }

  /// Moves on once both the scene has played and the account has loaded.
  /// If the account is slower, Enzo stays awake (blinking, looking around)
  /// until it's ready, rather than the scene playing again.
  void _finishWhenReady() {
    if (_sequenceDone && _readyToNavigate) _navigate();
  }

  /// Opened from the home-screen widget: don't make the user sit through the
  /// scene. As soon as the account is loaded, fade it out and open
  /// straight onto the chat, with Home underneath for Back. Only for a
  /// signed-in, set-up account; otherwise the usual route, and Home opens
  /// the chat afterwards if the request is still fresh.
  void _maybeOpenChat() {
    final profile = _pendingProfile;
    if (_navigated ||
        !_readyToNavigate ||
        !PendingChat.isWaiting ||
        _pendingUser == null ||
        profile == null ||
        !profile.isOnboardingComplete ||
        profile.name.isEmpty) {
      return;
    }
    _navigated = true;
    _exit.forward().whenComplete(() {
      if (!mounted) return;
      final link = PendingChat.take();
      final navigator = Navigator.of(context);
      navigator.pushAndRemoveUntil(
        InstantPageRoute<void>(builder: (_) => HomeScreen(profile: profile)),
        (_) => false,
      );
      if (link != null) {
        navigator.push(
          AssistantScreen.route(
            name: profile.name,
            listen: link.voice,
            focus: !link.voice,
            instant: true,
          ),
        );
      }
    });
  }

  /// Work out where this user belongs, from their *account* rather than from
  /// this device.
  ///
  /// Onboarding used to be gated on a `SharedPreferences` flag that sign-out
  /// wipes, so every returning user was marched back through it. Nothing about
  /// "I already set this up" belongs to a device — a reinstall or a second
  /// phone would have done the same thing.
  Future<void> _loadAuthState() async {
    // Read before the first await: this widget can be disposed mid-flight and
    // `context` must not be touched afterwards.
    final commitmentStore = context.read<CommitmentStore>();

    final user = (widget.currentUser ?? () => AuthService().currentUser)();
    if (user == null) {
      _pendingUser = null;
      _pendingProfile = null;
      _readyToNavigate = true;
      return;
    }

    final cached = await _profileStore.load();

    // Onboarding cannot finish without at least one fixed weekly slot, and
    // those are stored per account on the server. Their presence is therefore
    // a trustworthy answer to "has this login been through onboarding?" — and
    // one no amount of clearing local storage can lose.
    await commitmentStore.load();
    final onboarded = commitmentStore.error == null
        ? commitmentStore.hasAny
        // Offline or backend down: no answer available, so trust what this
        // device remembers rather than send a returning user back to setup.
        : cached.isOnboardingComplete;

    // Accounts created before the name moved onto Firebase still only have it
    // on the device. Carry it across once, so the next sign-out does not lose
    // it.
    var name = user.displayName ?? '';
    if (name.isEmpty && cached.name.isNotEmpty) {
      name = cached.name;
      await AuthService().updateDisplayName(name);
    }

    final profile = UserProfile(
      name: name,
      primaryTask: cached.primaryTask,
      isOnboardingComplete: onboarded,
    );
    // Keep the device copy in step, so it is a usable fallback next time the
    // server cannot be reached.
    if (onboarded) await _profileStore.save(profile);

    _pendingUser = user;
    _pendingProfile = profile;
    _readyToNavigate = true;
  }

  void _navigate() {
    if (!mounted || _navigated) {
      return;
    }
    _navigated = true;

    final user = _pendingUser;
    final profile = _pendingProfile;

    if (user == null) {
      Navigator.of(
        context,
      ).pushReplacement(MaterialPageRoute(builder: (_) => const LoginScreen()));
      return;
    }

    if (profile!.isOnboardingComplete) {
      // Onboarded, but the name did not survive — an account from before it
      // moved onto the Firebase profile. Ask for that one thing rather than
      // the whole flow.
      if (profile.name.isEmpty) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => NameCaptureScreen(profile: profile),
          ),
        );
        return;
      }
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => HomeScreen(profile: profile)),
      );
      return;
    }

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const OnboardingFlow()),
    );
  }

  @override
  void dispose() {
    PendingChat.changes.removeListener(_maybeOpenChat);
    _reducedHold?.cancel();
    _exit.dispose();
    _scene.dispose();
    _enzo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      // The timeline's background, so the splash already feels like Home.
      body: Stack(
        children: [
          const Positioned.fill(child: PatternBackground()),
          Positioned.fill(
            child: FadeTransition(
              opacity: ReverseAnimation(_exit),
              // The full screen, not the safe area: the words run to its
              // very edges.
              child: Semantics(
                label: 'Saarthi',
                container: true,
                excludeSemantics: true,
                child: AnimatedBuilder(
                  animation: _scene,
                  // Reduce Motion shows the last moment: SAARTHI chosen.
                  builder: (context, _) => ReaderScene(
                    t: reduceMotion
                        ? ReaderTimeline.total
                        : _scene.value * ReaderTimeline.total,
                    enzo: _enzo,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

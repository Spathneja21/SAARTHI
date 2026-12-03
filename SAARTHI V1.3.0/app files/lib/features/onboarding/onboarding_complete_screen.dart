import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/data/models/user_profile.dart';
import '../avatar/saarthi_avatar.dart';
import '../home/home_screen.dart';
import 'onboarding_flow.dart';

class OnboardingCompleteScreen extends StatefulWidget {
  const OnboardingCompleteScreen({super.key, required this.profile});

  final UserProfile profile;

  @override
  State<OnboardingCompleteScreen> createState() =>
      _OnboardingCompleteScreenState();
}

class _OnboardingCompleteScreenState extends State<OnboardingCompleteScreen> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Long enough for Enzo's celebration hop to land and the line to be read.
    _timer = Timer(const Duration(milliseconds: 3000), _goToHome);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _goToHome() {
    if (!mounted) {
      return;
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => HomeScreen(profile: widget.profile)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Flies in from the corner of the setup page.
                const Hero(
                  tag: OnboardingFlow.enzoHeroTag,
                  child: SaarthiAvatar(size: 120, mood: AvatarMood.celebrate),
                ),
                const SizedBox(height: 24),
                Text(
                  "Now that I have your fixed schedule, let's get started.",
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

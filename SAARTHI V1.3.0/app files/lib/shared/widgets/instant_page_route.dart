import 'package:flutter/material.dart';

/// A page that appears without sliding in, but leaves like any other page:
/// a slide out, and the iOS back-swipe. For opening the app straight onto a
/// screen (the home-screen widget), where a slide would look like a detour.
class InstantPageRoute<T> extends MaterialPageRoute<T> {
  InstantPageRoute({required super.builder});

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 300);
}

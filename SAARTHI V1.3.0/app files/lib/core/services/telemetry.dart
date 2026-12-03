import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

/// Crash reports and anonymous usage counts, through Firebase Crashlytics and
/// Analytics.
///
/// What leaves the phone: crashes and uncaught errors (the stack, the phone
/// model and OS version), and a few named events with small counts or kinds,
/// e.g. `plan_day` with `placed: 4`. Never task titles, chat text, sleep times
/// or the email address: the privacy policy promises exactly this. The user is
/// known only by Firebase's random user id.
///
/// Off in debug builds, so development doesn't pollute the numbers or swallow
/// errors from the console; a no-op where Firebase isn't set up (tests).
abstract final class Telemetry {
  static bool get _ready => Firebase.apps.isNotEmpty;

  /// Call once, after Firebase starts.
  static Future<void> init() async {
    if (!_ready) return;
    const collect = !kDebugMode;
    await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(collect);
    await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(collect);
    if (!collect) return;
    // Errors inside Flutter (build, layout, paint): reported, not fatal.
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      FirebaseCrashlytics.instance.recordFlutterError(details);
    };
    // Anything else nobody caught, including async errors: a crash.
    PlatformDispatcher.instance.onError = (error, stack) {
      FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
      return true;
    };
  }

  /// Ties reports to the signed-in account's random Firebase id (null on
  /// sign-out), so one person's crashes can be told apart from many people's.
  static void setUser(String? uid) {
    if (!_ready) return;
    _quiet(FirebaseCrashlytics.instance.setUserIdentifier(uid ?? ''));
    _quiet(FirebaseAnalytics.instance.setUserId(id: uid));
  }

  /// A usage event. [params] are counts and kinds only, never user content.
  static void event(String name, [Map<String, Object>? params]) {
    if (!_ready) return;
    _quiet(FirebaseAnalytics.instance.logEvent(name: name, parameters: params));
  }

  /// Analytics must never break the app: failures are dropped.
  static void _quiet(Future<void> f) => unawaited(f.catchError((Object _) {}));
}

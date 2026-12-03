import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../features/auth/login_screen.dart';
import '../../features/auth/reset_password_screen.dart';

/// A link into the app: from the password-reset page on the web, or from
/// the home-screen widget.
sealed class DeepLink {
  const DeepLink();
}

/// `saarthi://reset-password?oobCode=…`: set a new password in the app.
class ResetPasswordLink extends DeepLink {
  const ResetPasswordLink(this.code);
  final String code;
}

/// `saarthi://login?email=…`: back to sign in, e.g. after resetting the
/// password on the web.
class LoginLink extends DeepLink {
  const LoginLink(this.email);
  final String? email;
}

/// `saarthi://chat` (keyboard up) or `saarthi://chat?voice=1` (listening
/// straight away): Enzo's chat, from the home-screen widget.
class ChatLink extends DeepLink {
  const ChatLink({this.voice = false});
  final bool voice;
}

/// A chat a widget asked for, waiting for Home to open it. Home opens it
/// rather than the link handler, because at launch the splash screen
/// replaces whatever is on top of it when it finishes.
class PendingChat {
  PendingChat._();

  static final ValueNotifier<ChatLink?> _link = ValueNotifier(null);
  static DateTime _at = DateTime.fromMillisecondsSinceEpoch(0);

  /// An old request (the user was signed out, say) is not acted on later.
  static const maxAge = Duration(minutes: 2);

  static Listenable get changes => _link;

  static void request(ChatLink link) {
    _at = DateTime.now();
    _link.value = null; // the same request twice still notifies
    _link.value = link;
  }

  /// Whether a fresh request is waiting, without taking it.
  static bool get isWaiting =>
      _link.value != null && DateTime.now().difference(_at) <= maxAge;

  /// The waiting request, if fresh, and clears it.
  static ChatLink? take() {
    final link = _link.value;
    _link.value = null;
    if (link == null || DateTime.now().difference(_at) > maxAge) return null;
    return link;
  }
}

/// Reads a `saarthi://` link; null for anything the app doesn't handle.
DeepLink? parseDeepLink(Uri uri) {
  if (uri.scheme != 'saarthi') return null;
  // `saarthi://reset-password` puts the target in the host;
  // `saarthi:///reset-password` or `saarthi:reset-password` in the path.
  final target = uri.host.isNotEmpty
      ? uri.host
      : (uri.pathSegments.isNotEmpty ? uri.pathSegments.first : '');
  switch (target.toLowerCase()) {
    case 'reset-password':
      final code = uri.queryParameters['oobCode']?.trim() ?? '';
      return code.isEmpty ? null : ResetPasswordLink(code);
    case 'login':
      final email = uri.queryParameters['email']?.trim();
      return LoginLink(email == null || email.isEmpty ? null : email);
    case 'chat':
      final voice = uri.queryParameters['voice'];
      return ChatLink(voice: voice == '1' || voice == 'true');
  }
  return null;
}

/// Listens for `saarthi://` links (the one that launched the app, and any
/// later ones) and opens the matching screen.
class DeepLinkHandler {
  DeepLinkHandler(this.navigatorKey);

  final GlobalKey<NavigatorState> navigatorKey;
  StreamSubscription<Uri>? _sub;
  String? _last;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);

  void start() {
    _sub ??= AppLinks().uriLinkStream.listen(_handle, onError: (_) {});
  }

  void dispose() => _sub?.cancel();

  void _handle(Uri uri) {
    // The launch link can arrive twice (as the initial link and on the
    // stream); act on it once.
    final now = DateTime.now();
    if (uri.toString() == _last && now.difference(_lastAt).inSeconds < 3) {
      return;
    }
    _last = uri.toString();
    _lastAt = now;

    final link = parseDeepLink(uri);
    if (link == null) return;
    if (link is ChatLink) {
      PendingChat.request(link);
      return;
    }
    _open(link);
  }

  void _open(DeepLink link, {int tries = 0}) {
    final nav = navigatorKey.currentState;
    if (nav == null) {
      // At launch the navigator may not be built yet: try after the frame.
      if (tries < 20) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _open(link, tries: tries + 1),
        );
      }
      return;
    }
    switch (link) {
      case ResetPasswordLink(:final code):
        // Replaces whatever is showing (the splash included, which would
        // otherwise navigate on top of it once its animation ends).
        nav.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => ResetPasswordScreen(code: code)),
          (_) => false,
        );
      case LoginLink(:final email):
        // Only useful when signed out; a signed-in user stays where they are.
        if (FirebaseAuth.instance.currentUser != null) return;
        nav.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => LoginScreen(initialEmail: email)),
          (_) => false,
        );
      case ChatLink():
        PendingChat.request(link);
    }
  }
}

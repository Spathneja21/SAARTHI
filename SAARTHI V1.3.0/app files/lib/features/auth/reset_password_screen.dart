import 'package:flutter/material.dart';

import '../../core/services/auth_service.dart';
import '../avatar/saarthi_avatar.dart';
import '../splash/splash_screen.dart';
import 'login_screen.dart';

/// Sets a new password from a reset link opened in the app
/// (`saarthi://reset-password?oobCode=…`, handed over by the reset page).
///
/// Checks the link first, so an expired or used one says so straight away
/// instead of after the user has typed a new password. On success it signs
/// the user in with the new password and goes on to their account.
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({
    super.key,
    required this.code,
    this.verify,
    this.confirm,
    this.signIn,
    this.currentEmail,
  });

  /// The link's one-time code (Firebase's `oobCode`).
  final String code;

  // Overridable for tests; the defaults go to Firebase.
  final Future<String> Function(String code)? verify;
  final Future<void> Function(String code, String password)? confirm;
  final Future<void> Function(String email, String password)? signIn;
  final String? Function()? currentEmail;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  // Late: only built when a default (Firebase) call is actually used.
  late final _auth = AuthService();

  /// The account the link is for; null while the link is being checked.
  String? _email;

  /// Set when the link itself is no good (expired, used, malformed).
  String? _linkError;

  /// Set when saving failed but the link may still work (weak password,
  /// network).
  String? _saveError;
  bool _saving = false;
  bool _done = false;
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    try {
      final email = await (widget.verify ?? _auth.verifyPasswordResetCode)(
        widget.code,
      );
      if (mounted) setState(() => _email = email);
    } catch (e) {
      if (mounted) setState(() => _linkError = e.toString());
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final password = _password.text;
    try {
      await (widget.confirm ?? _auth.confirmPasswordReset)(
        widget.code,
        password,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = e.toString();
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _done = true);

    // Signed in as nobody, or as this same account: sign in with the new
    // password. Someone else's session on this phone is left alone.
    final signedInAs =
        (widget.currentEmail ?? () => _auth.currentUser?.email)();
    var signedIn = false;
    if (signedInAs == null || signedInAs == _email) {
      try {
        await (widget.signIn ?? _auth.signInWithEmailPassword)(
          _email!,
          password,
        );
        signedIn = true;
      } catch (_) {
        // The password is changed either way; the login screen takes it
        // from here.
      }
    }
    // A moment for Enzo's celebration before moving on.
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => signedIn || signedInAs != null
            ? const SplashScreen()
            : LoginScreen(initialEmail: _email),
      ),
      (_) => false,
    );
  }

  void _backToLogin() {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  AvatarMood get _mood {
    if (_done) return AvatarMood.celebrate;
    if (_linkError != null) return AvatarMood.concerned;
    if (_email == null) return AvatarMood.thinking;
    if (_saveError != null) return AvatarMood.sad;
    return AvatarMood.curious;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: SaarthiAvatar(size: 120, mood: _mood)),
                const SizedBox(height: 24),
                ..._body(theme, muted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _body(ThemeData theme, Color muted) {
    final title = theme.textTheme.headlineMedium?.copyWith(
      fontWeight: FontWeight.bold,
    );
    final sub = theme.textTheme.bodyMedium?.copyWith(color: muted);

    if (_done) {
      return [
        Text('Password changed', style: title, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text('Signing you in…', style: sub, textAlign: TextAlign.center),
      ];
    }
    if (_linkError != null) {
      return [
        Text(
          "This link didn't work",
          style: title,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(_linkError!, style: sub, textAlign: TextAlign.center),
        const SizedBox(height: 40),
        SizedBox(
          height: 52,
          child: ElevatedButton(
            onPressed: _backToLogin,
            child: const Text('Back to sign in'),
          ),
        ),
      ];
    }
    if (_email == null) {
      return [
        Text('Checking your link…', style: sub, textAlign: TextAlign.center),
      ];
    }
    return [
      Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Choose a new password',
              style: title,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text('for $_email', style: sub, textAlign: TextAlign.center),
            const SizedBox(height: 40),
            TextFormField(
              controller: _password,
              obscureText: _obscure,
              autofocus: true,
              autofillHints: const [AutofillHints.newPassword],
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'New password',
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              validator: (v) => (v == null || v.length < 6)
                  ? 'Use at least 6 characters'
                  : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _confirm,
              obscureText: _obscure,
              autofillHints: const [AutofillHints.newPassword],
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _save(),
              decoration: const InputDecoration(
                labelText: 'Confirm new password',
              ),
              validator: (v) =>
                  v != _password.text ? "The passwords don't match" : null,
            ),
            const SizedBox(height: 24),
            if (_saveError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: Text(
                  _saveError!,
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            SizedBox(
              height: 52,
              child: _saving
                  ? const Center(child: CircularProgressIndicator())
                  : ElevatedButton(
                      onPressed: _save,
                      child: const Text('Save new password'),
                    ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _saving ? null : _backToLogin,
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    ];
  }
}

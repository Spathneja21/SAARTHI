import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/features/auth/reset_password_screen.dart';

/// The in-app reset screen, with Firebase swapped out.
void main() {
  Future<void> pump(WidgetTester tester, ResetPasswordScreen screen) async {
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Leaves, letting Enzo's and the screen's timers run out.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  }

  testWidgets('a bad link says so before asking for a password', (
    tester,
  ) async {
    await pump(
      tester,
      ResetPasswordScreen(
        code: 'old',
        verify: (_) async => throw 'This link has expired.',
      ),
    );
    expect(find.text("This link didn't work"), findsOneWidget);
    expect(find.text('This link has expired.'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    await leave(tester);
  });

  testWidgets('mismatched passwords are caught before saving', (tester) async {
    var saved = false;
    await pump(
      tester,
      ResetPasswordScreen(
        code: 'c',
        verify: (_) async => 'me@example.com',
        confirm: (_, _) async => saved = true,
      ),
    );
    expect(find.text('for me@example.com'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), 'secret1');
    await tester.enterText(find.byType(TextFormField).at(1), 'secret2');
    await tester.tap(find.text('Save new password'));
    await tester.pump();
    expect(find.text("The passwords don't match"), findsOneWidget);
    expect(saved, isFalse);
    await leave(tester);
  });

  testWidgets('saving sets the password, then signs that account in', (
    tester,
  ) async {
    String? savedWith;
    String? signedInAs;
    await pump(
      tester,
      ResetPasswordScreen(
        code: 'c',
        verify: (_) async => 'me@example.com',
        confirm: (code, pw) async => savedWith = '$code/$pw',
        signIn: (email, _) async => signedInAs = email,
        currentEmail: () => null,
      ),
    );
    await tester.enterText(find.byType(TextFormField).at(0), 'secret1');
    await tester.enterText(find.byType(TextFormField).at(1), 'secret1');
    await tester.tap(find.text('Save new password'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(savedWith, 'c/secret1');
    expect(signedInAs, 'me@example.com');
    expect(find.text('Password changed'), findsOneWidget);
    await leave(tester);
  });

  testWidgets("someone else's session on the phone is left alone", (
    tester,
  ) async {
    var signedIn = false;
    await pump(
      tester,
      ResetPasswordScreen(
        code: 'c',
        verify: (_) async => 'me@example.com',
        confirm: (_, _) async {},
        signIn: (_, _) async => signedIn = true,
        currentEmail: () => 'someone.else@example.com',
      ),
    );
    await tester.enterText(find.byType(TextFormField).at(0), 'secret1');
    await tester.enterText(find.byType(TextFormField).at(1), 'secret1');
    await tester.tap(find.text('Save new password'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(signedIn, isFalse);
    await leave(tester);
  });
}

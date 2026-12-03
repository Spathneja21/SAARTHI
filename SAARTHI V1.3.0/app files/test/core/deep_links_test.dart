import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/services/deep_links.dart';

void main() {
  test('a reset link carries its code', () {
    final link = parseDeepLink(
      Uri.parse('saarthi://reset-password?oobCode=abc123&mode=resetPassword'),
    );
    expect(link, isA<ResetPasswordLink>());
    expect((link as ResetPasswordLink).code, 'abc123');
  });

  test('a reset link without a code is ignored', () {
    expect(parseDeepLink(Uri.parse('saarthi://reset-password')), isNull);
    expect(
      parseDeepLink(Uri.parse('saarthi://reset-password?oobCode=')),
      isNull,
    );
  });

  test('the target may sit in the path instead of the host', () {
    expect(
      parseDeepLink(Uri.parse('saarthi:///reset-password?oobCode=x')),
      isA<ResetPasswordLink>(),
    );
  });

  test('a login link may carry the email', () {
    final link = parseDeepLink(Uri.parse('saarthi://login?email=a%40b.com'));
    expect((link as LoginLink).email, 'a@b.com');
    expect(
      (parseDeepLink(Uri.parse('saarthi://login')) as LoginLink).email,
      isNull,
    );
  });

  test('other schemes and unknown targets are ignored', () {
    expect(parseDeepLink(Uri.parse('https://saarthi.app/login')), isNull);
    expect(parseDeepLink(Uri.parse('saarthi://somewhere')), isNull);
  });

  test('the widget opens the chat, listening when the mic was tapped', () {
    final plain = parseDeepLink(Uri.parse('saarthi://chat'));
    expect((plain as ChatLink).voice, isFalse);
    final voice = parseDeepLink(Uri.parse('saarthi://chat?voice=1'));
    expect((voice as ChatLink).voice, isTrue);
  });

  test('a chat request is taken once, and only while fresh', () {
    PendingChat.request(const ChatLink(voice: true));
    expect(PendingChat.take()?.voice, isTrue);
    expect(PendingChat.take(), isNull);
  });
}

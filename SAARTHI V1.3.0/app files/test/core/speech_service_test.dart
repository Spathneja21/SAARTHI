import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/services/speech_service.dart';

void main() {
  test('silence asks the user to try again', () {
    expect(describeSpeechError('error_no_match'), contains('try again'));
    expect(describeSpeechError('error_speech_timeout'), contains('try again'));
  });

  test('a permission problem points at Settings, not at the mic', () {
    // iOS never shows the permission prompt twice, so tapping the mic again
    // cannot fix this.
    expect(describeSpeechError('error_permission'), contains('Settings'));
  });

  test('an unrecognised code is still readable and keeps the code', () {
    final message = describeSpeechError('error_something_new');
    expect(message, contains('error_something_new'));
    expect(message, contains('Try again'));
  });

  test('a recogniser that cannot start says to type instead of retrying', () {
    // 300 is Apple's "failed to initialize recognizer": the speech model is
    // missing or broken (the Simulator's often is). Retrying cannot fix it.
    for (final code in [
      'error_unknown (300)',
      'error_assets_not_installed',
      'error_speech_recognizer_disabled',
    ]) {
      final message = describeSpeechError(code);
      expect(message, contains('Type'), reason: code);
      expect(message, isNot(contains('Try again')), reason: code);
    }
  });
}

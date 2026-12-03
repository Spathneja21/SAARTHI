import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi/core/services/speech_service.dart';

Map<String, String> voice(String name, String locale, String quality,
        {String? gender = 'female', String? id}) =>
    {
      'name': name,
      'locale': locale,
      'quality': quality,
      'gender': ?gender,
      'identifier': id ?? 'com.apple.voice.$quality.$locale.$name',
    };

void main() {
  test('better quality wins over a preferred accent', () {
    final picked = pickReplyVoice([
      voice('Isha', 'en-IN', 'default'),
      voice('Ava', 'en-US', 'premium'),
      voice('Samantha', 'en-US', 'enhanced'),
    ]);
    expect(picked?['name'], 'Ava');
  });

  test('at equal quality, Indian English first', () {
    final picked = pickReplyVoice([
      voice('Samantha', 'en-US', 'default'),
      voice('Isha', 'en-IN', 'default'),
      voice('Kate', 'en-GB', 'default'),
    ]);
    expect(picked?['name'], 'Isha');
  });

  test('never a male, novelty or Eloquence voice', () {
    final picked = pickReplyVoice([
      voice('Rishi', 'en-IN', 'premium', gender: 'male'),
      voice('Bubbles', 'en-US', 'default',
          id: 'com.apple.speech.synthesis.voice.Bubbles'),
      voice('Sandy', 'en-US', 'default', id: 'com.apple.eloquence.en-US.Sandy'),
      voice('Samantha', 'en-US', 'default'),
    ]);
    expect(picked?['name'], 'Samantha');
  });

  test('a known female voice with no gender reported still counts', () {
    final picked = pickReplyVoice([
      voice('Samantha', 'en-US', 'enhanced', gender: null),
      voice('Daniel', 'en-GB', 'enhanced', gender: null),
    ]);
    expect(picked?['name'], 'Samantha');
  });

  test('no English female voice keeps the default', () {
    expect(pickReplyVoice([voice('Lekha', 'hi-IN', 'default')]), isNull);
    expect(pickReplyVoice([]), isNull);
  });
}

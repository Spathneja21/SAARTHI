import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/features/home/greetings.dart';

DateTime _at(int hour) => DateTime(2026, 9, 30, hour);

final List<Greeting> _all = [
  ...anyTimeGreetings,
  ...dayPartGreetings.values.expand((l) => l),
];

void main() {
  test('hours fall into the right part of the day', () {
    expect(DayPart.of(_at(4)), DayPart.lateNight);
    expect(DayPart.of(_at(5)), DayPart.morning);
    expect(DayPart.of(_at(11)), DayPart.morning);
    expect(DayPart.of(_at(12)), DayPart.afternoon);
    expect(DayPart.of(_at(16)), DayPart.afternoon);
    expect(DayPart.of(_at(17)), DayPart.evening);
    expect(DayPart.of(_at(21)), DayPart.evening);
    expect(DayPart.of(_at(22)), DayPart.lateNight);
    expect(DayPart.of(_at(0)), DayPart.lateNight);
  });

  test('a pick only ever comes from any-time lines or the current bracket',
      () {
    final random = Random(7);
    for (final part in DayPart.values) {
      final hour = switch (part) {
        DayPart.morning => 8,
        DayPart.afternoon => 14,
        DayPart.evening => 19,
        DayPart.lateNight => 23,
      };
      final allowed = {...anyTimeGreetings, ...dayPartGreetings[part]!};
      for (var i = 0; i < 200; i++) {
        expect(allowed, contains(pickGreeting(_at(hour), random: random)));
      }
    }
  });

  test('morning lines never show up late at night', () {
    final random = Random(1);
    final seen = {
      for (var i = 0; i < 500; i++) pickGreeting(_at(23), random: random),
    };
    expect(seen.intersection(dayPartGreetings[DayPart.morning]!.toSet()),
        isEmpty);
  });

  test('every bare form fits the header on its own', () {
    for (final g in _all) {
      expect(g.bare.runes.length, lessThanOrEqualTo(maxGreetingLength),
          reason: g.bare);
    }
  });

  test('every named form actually has a slot for the name', () {
    for (final g in _all.where((g) => g.named != null)) {
      expect(g.named, contains('{name}'));
    }
  });

  test('whatever the name, the shown greeting never exceeds the limit', () {
    for (final name in ['Al', 'shabd', 'Alexandria', 'Christopher-James']) {
      for (final g in _all) {
        expect(formatGreeting(g, name).runes.length,
            lessThanOrEqualTo(maxGreetingLength),
            reason: '$name / ${g.bare}');
      }
    }
  });

  test('the name is used when it fits, dropped when it does not', () {
    // 16 characters exactly: kept.
    expect(formatGreeting(const Greeting('Hey there, {name}', 'Hey there!'), 'shabd'),
        'Hey there, shabd');
    // 23 characters: the bare form instead.
    expect(
        formatGreeting(
            const Greeting("Look who's back, {name}!", "Look who's back!"), 'shabd'),
        "Look who's back!");
    // The name is trimmed before measuring.
    expect(formatGreeting(const Greeting('Oh hi, {name}!', 'Oh hi there!'), '  shabd  '),
        'Oh hi, shabd!');
  });

  test('no name on file shows the bare form, never a hole', () {
    const g = Greeting('The boss is in, {name}', 'The boss is in!');
    expect(formatGreeting(g, ''), 'The boss is in!');
    expect(formatGreeting(g, '   '), 'The boss is in!');
  });

  test('greetings are plain text, with no emoji', () {
    for (final g in _all) {
      for (final line in [g.bare, ?g.named]) {
        expect(line.runes.every((r) => r < 0x80), isTrue, reason: line);
      }
    }
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi/core/api/dto/commitment_dto.dart';
import 'package:saarthi/core/data/models/sleep_pattern.dart';

/// What the server would hand back for these requests.
List<FixedCommitmentDto> _saved(List<FixedCommitmentCreateRequest> reqs) => [
  for (final (i, r) in reqs.indexed)
    FixedCommitmentDto(
      id: 'c$i',
      title: r.title,
      recurrence: r.recurrence,
      weekday: r.weekday,
      startMinute: r.startMinute,
      endMinute: r.endMinute,
      isActive: true,
    ),
];

void main() {
  test('a night across midnight is two daily pieces', () {
    final reqs = const SleepPattern(bedMinute: 1380, wakeMinute: 420).toRequests();
    expect(reqs.map((r) => (r.recurrence, r.startMinute, r.endMinute)), [
      (CommitmentRecurrence.daily, 1380, 1440),
      (CommitmentRecurrence.daily, 0, 420),
    ]);
    expect(reqs.every((r) => r.title == 'Sleep'), isTrue);
  });

  test('a bedtime after midnight is one piece', () {
    final reqs = const SleepPattern(bedMinute: 90, wakeMinute: 540).toRequests();
    expect(reqs.map((r) => (r.startMinute, r.endMinute)), [(90, 540)]);
  });

  test('every piece passes the server rule end > start', () {
    for (final p in const [
      SleepPattern(bedMinute: 1380, wakeMinute: 420),
      SleepPattern(bedMinute: 0, wakeMinute: 480),
      SleepPattern(bedMinute: 1320, wakeMinute: 360, weekendBedMinute: 60, weekendWakeMinute: 600),
    ]) {
      for (final r in p.toRequests()) {
        expect(r.endMinute, greaterThan(r.startMinute), reason: '$p');
        expect(r.startMinute, inInclusiveRange(0, 1439));
        expect(r.endMinute, inInclusiveRange(1, 1440));
      }
    }
  });

  test('weekend nights are Friday and Saturday', () {
    final reqs = const SleepPattern(
      bedMinute: 1380, wakeMinute: 420,
      weekendBedMinute: 0, weekendWakeMinute: 540,
    ).toRequests();
    expect(reqs.every((r) => r.recurrence == CommitmentRecurrence.weekly), isTrue);
    // Saturday and Sunday mornings: the lie-in, as one piece from midnight.
    for (final d in [5, 6]) {
      expect(
          reqs
              .where((r) => r.weekday == d && r.startMinute == 0)
              .map((r) => (r.startMinute, r.endMinute)),
          [(0, 540)]);
    }
    // Friday evening has no 23:00 piece (the late bedtime starts at midnight);
    // Friday morning still wakes at 7.
    expect(reqs.where((r) => r.weekday == 4).map((r) => (r.startMinute, r.endMinute)),
        [(0, 420)]);
    // Sunday night is a school night again.
    expect(reqs.where((r) => r.weekday == 6 && r.endMinute == 1440).single.startMinute, 1380);
  });

  test('round-trips through the server', () {
    for (final p in const [
      SleepPattern(bedMinute: 1380, wakeMinute: 420),
      SleepPattern(bedMinute: 90, wakeMinute: 540),
      SleepPattern(bedMinute: 1380, wakeMinute: 420, weekendBedMinute: 30, weekendWakeMinute: 570),
      SleepPattern(bedMinute: 1320, wakeMinute: 360, weekendBedMinute: 1410, weekendWakeMinute: 480),
    ]) {
      expect(SleepPattern.fromCommitments(_saved(p.toRequests())), p);
    }
  });

  test('same weekend times collapse to daily', () {
    const p = SleepPattern(
      bedMinute: 1380, wakeMinute: 420,
      weekendBedMinute: 1380, weekendWakeMinute: 420,
    );
    expect(p.toRequests().every((r) => r.recurrence == CommitmentRecurrence.daily), isTrue);
  });

  test('only sleep commitments count', () {
    expect(SleepPattern.fromCommitments([]), isNull);
    final cls = FixedCommitmentDto(
      id: 'x', title: 'Maths', recurrence: CommitmentRecurrence.weekly,
      weekday: 0, startMinute: 540, endMinute: 600, isActive: true,
    );
    expect(SleepPattern.fromCommitments([cls]), isNull);
    expect(SleepPattern.isSleep(cls), isFalse);
  });

  test('rejects nights too short or too long', () {
    expect(SleepPattern.isValidNight(420, 420), isFalse);
    expect(SleepPattern.isValidNight(1380, 60), isFalse); // 2 h
    expect(SleepPattern.isValidNight(1200, 720), isFalse); // 16 h
    expect(SleepPattern.isValidNight(1380, 420), isTrue);
  });
}

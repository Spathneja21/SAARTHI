import 'package:flutter/foundation.dart';

/// `GET /schedule/cpsat/energy-curve`: how energetic Saarthi thinks the user
/// is at each hour, 0–1.
///
/// [typical] is the starting guess every user gets. [today] is the user's own
/// curve for today's weekday, pulled away from the guess by the tasks they
/// actually finished (towards 1) or dropped (towards 0) at each hour. The
/// planner places tasks with it, so this is the "why" behind a lot of times.
@immutable
class EnergyCurveDto {
  const EnergyCurveDto({
    required this.typical,
    required this.today,
    required this.personalOn,
  });

  /// Hour (0–23) to energy (0–1).
  final List<double> typical;
  final List<double> today;

  /// False when the server runs with the learned curve switched off; [today]
  /// then equals [typical].
  final bool personalOn;

  /// Has the user's history moved the curve anywhere yet?
  bool get isLearned =>
      personalOn &&
      [
        for (var h = 0; h < 24; h++) (today[h] - typical[h]).abs(),
      ].any((d) => d > 0.02);

  /// The best two-hour window in waking hours (06:00–22:00), as its start hour.
  int get bestStartHour {
    var best = 6;
    var bestSum = -1.0;
    for (var h = 6; h <= 20; h++) {
      final sum = today[h] + today[h + 1];
      if (sum > bestSum) {
        bestSum = sum;
        best = h;
      }
    }
    return best;
  }

  static List<double> _hours(Object? json) {
    final map = json is Map ? json : const {};
    return [
      for (var h = 0; h < 24; h++)
        ((map['$h'] ?? map[h]) as num?)?.toDouble() ?? 0.5,
    ];
  }

  factory EnergyCurveDto.fromJson(Map<String, dynamic> json) => EnergyCurveDto(
    typical: _hours(json['static_energy']),
    today: _hours(json['personal_energy']),
    personalOn: json['personal_on'] as bool? ?? true,
  );
}

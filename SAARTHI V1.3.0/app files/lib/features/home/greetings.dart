import 'dart:math';

/// The home screen's greeting: a random line suited to the time of day.
///
/// Each visit draws from the any-time lines plus the current bracket's, so
/// "Rise and grind" never turns up at 11pm. The line is picked once per visit
/// by the caller — re-picking on every rebuild would make the header flicker
/// with each swipe between pages.

/// Where [DateTime.hour] falls in the day, for choosing greetings.
enum DayPart {
  /// 05:00 – 11:59
  morning,

  /// 12:00 – 16:59
  afternoon,

  /// 17:00 – 21:59
  evening,

  /// 22:00 – 04:59
  lateNight;

  static DayPart of(DateTime time) {
    final h = time.hour;
    if (h >= 5 && h < 12) return DayPart.morning;
    if (h >= 12 && h < 17) return DayPart.afternoon;
    if (h >= 17 && h < 22) return DayPart.evening;
    return DayPart.lateNight;
  }
}

/// The longest greeting the header shows, in characters.
const int maxGreetingLength = 16;

/// One greeting, in two forms.
///
/// [named] carries the user's name (`{name}`) and is used when the result
/// fits in [maxGreetingLength]; otherwise, or with no name on file, the
/// shorter [bare] form is shown instead. Plain text only — no emoji;
/// exclamation marks carry the energy.
class Greeting {
  const Greeting(this.named, this.bare);

  /// Always without a name.
  const Greeting.bare(this.bare) : named = null;

  final String? named;
  final String bare;
}

const List<Greeting> anyTimeGreetings = [
  Greeting('Hey there, {name}', 'Hey there!'),
  Greeting('Oh hi, {name}!', 'Oh hi there!'),
  Greeting("Look who's back, {name}!", "Look who's back!"),
  Greeting('Ready, {name}?', 'Ready to roll?'),
  Greeting('{name}, reporting in?', 'Reporting in?'),
  Greeting("Let's do this, {name}!", "Let's do this!"),
  Greeting("Plot twist: it's {name}", 'Plot twist: you!'),
  Greeting.bare('Hello, legend!'),
  Greeting('The boss is in, {name}', 'The boss is in!'),
  Greeting("What's the plan, {name}?", "What's the plan?"),
];

const Map<DayPart, List<Greeting>> dayPartGreetings = {
  DayPart.morning: [
    Greeting('Rise and grind, {name}!', 'Rise and grind!'),
    Greeting('Morning, {name}!', 'Good morning!'),
    Greeting('Coffee first, {name}?', 'Coffee first?'),
    Greeting('Fresh day, {name}', 'Fresh day!'),
    Greeting("Up and at 'em, {name}!", "Up and at 'em!"),
  ],
  DayPart.afternoon: [
    Greeting('Afternoon, {name}', 'Good afternoon!'),
    Greeting('Halfway there, {name}', 'Halfway there!'),
    Greeting('Post-lunch power, {name}', 'Post-lunch power'),
    Greeting('Still crushing it, {name}?', 'Crushing it?'),
  ],
  DayPart.evening: [
    Greeting('Evening, {name}!', 'Good evening!'),
    Greeting('Winding down, {name}?', 'Winding down?'),
    Greeting('One more thing, {name}?', 'One more thing?'),
    Greeting('Golden hour, {name}', 'Golden hour!'),
  ],
  DayPart.lateNight: [
    Greeting.bare('Midnight oil?'),
    Greeting('Still up, {name}?', 'Still up?'),
    Greeting('Night owl mode, {name}', 'Night owl mode!'),
    Greeting('Go to bed, {name}!', 'Go to bed!'),
  ],
};

/// A random greeting for [now]: any-time lines plus that part of the day's.
/// Turn it into text with [formatGreeting].
Greeting pickGreeting(DateTime now, {Random? random}) {
  final pool = [...anyTimeGreetings, ...dayPartGreetings[DayPart.of(now)]!];
  return pool[(random ?? Random()).nextInt(pool.length)];
}

/// The text to show: the named form when it fits in [maxGreetingLength],
/// otherwise the bare form. With no name on file the bare form is used too,
/// rather than leaving a hole where the name would go.
String formatGreeting(Greeting greeting, String name) {
  final trimmed = name.trim();
  final named = greeting.named;
  if (named != null && trimmed.isNotEmpty) {
    final text = named.replaceAll('{name}', trimmed);
    if (text.runes.length <= maxGreetingLength) return text;
  }
  return greeting.bare;
}

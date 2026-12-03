import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// How Enzo feels. Each mood is a face on the screen (eyes, brows, mouth,
/// blush) plus how the head moves and where it looks.
enum AvatarMood {
  /// Breathing, blinking, looking around at random.
  idle,

  /// The microphone is open: eyes wide, pulsing with the voice.
  listening,

  /// Waiting on the server: looking up and aside, eyes narrowed.
  thinking,

  /// Reading a reply aloud: a pixel mouth moves with the speech.
  talking,

  /// Pleased: "∩" eyes and a small bounce.
  happy,

  /// Delighted: big "∩" eyes, blush, twinkles on the screen.
  joy,

  /// A task finished: joy, with a hop and sparkles around the head.
  celebrate,

  /// Focused, getting down to business: short eyes under flat brows, steady
  /// head, looking straight ahead.
  serious,

  /// Caught off guard: big eyes, a small round mouth, a jolt.
  surprised,

  /// Let down: low, short eyes looking down, now and then a tear.
  sad,

  /// Fond: pulsing heart eyes and blush.
  love,

  /// Intrigued: one eye bigger under a raised brow.
  curious,

  /// Something is wrong or overdue: small, worried eyes.
  concerned,

  /// Quiet hours, or nothing to do: flat eyes and drifting "z"s.
  sleepy,

  /// Amazed: four-point star eyes that twinkle, and a double hop.
  starry,

  /// Cheerful: "^ ^" eyes and a bounce.
  cheerful,

  /// Playful: one eye open, the other shut in a "<", head tipped.
  wink,

  /// Giggling: eyes squeezed shut in "> <", shaking with it.
  laughing,

  /// Bashful: soft "⌒" eyes, blush, looking down and away.
  shy,

  /// Calm and pleased: soft "⌒" eyes and a slow sway.
  content,

  /// Daydreaming: eyes closed in a soft "◡", bubbles drifting up. An idle
  /// Enzo drifts into this on its own now and then.
  dreamy,
}

/// A pixel picture Enzo shows on its screen for a moment, in place of its
/// eyes: a quick reaction that says more than a face.
enum AvatarEmote { check, exclaim, question, heart, sleep }

/// A head movement layered over everything else.
enum AvatarGesture {
  /// Two quick nods: yes, got it.
  nod,

  /// A short shake: no, or that didn't work.
  shake,
}

/// Enzo's colours. The defaults are the team's Canva design; this is what
/// avatar customisation will change.
@immutable
class AvatarStyle {
  const AvatarStyle({
    this.head = const Color(0xFFFF8032),
    this.frame = const Color(0xFFFEFEFE),
    this.screen = const Color(0xFF000000),
    this.eyes = const Color(0xFF5CE1E6),
    this.blush = const Color(0xFFFF7AA8),
  });

  final Color head;
  final Color frame;
  final Color screen;
  final Color eyes;
  final Color blush;
}

/// Drives a [SaarthiAvatar] from outside: moods, where to look, gestures,
/// screen emotes, progress, and the screen's power-on and glitch effects.
class AvatarController extends ChangeNotifier {
  AvatarController({AvatarMood mood = AvatarMood.idle}) : _mood = mood;

  AvatarMood _mood;
  AvatarMood get mood => _mood;

  /// 0–1: microphone level while listening, speech level while talking.
  /// Left at null, the avatar animates a believable level on its own.
  double? level;

  int _reaction = 0;

  /// The mood to return to while a react() is showing, so a reaction on top
  /// of another still ends on the mood from before both.
  AvatarMood? _base;

  set mood(AvatarMood next) {
    _reaction++; // a mood set by hand cancels a pending react()
    _base = null;
    if (next == _mood) return;
    _mood = next;
    notifyListeners();
  }

  /// Shows [mood] for [hold], then returns to whatever it was before.
  Future<void> react(
    AvatarMood mood, {
    Duration hold = const Duration(milliseconds: 1800),
  }) async {
    final before = _base ?? _mood;
    _base = before;
    final id = ++_reaction;
    _mood = mood;
    notifyListeners();
    await Future<void>.delayed(hold);
    if (id != _reaction) return; // something newer took over
    _base = null;
    _mood = before;
    notifyListeners();
  }

  static const _pokes = [
    AvatarMood.wink,
    AvatarMood.laughing,
    AvatarMood.shy,
    AvatarMood.cheerful,
    AvatarMood.starry,
  ];
  int _pokeCount = 0;

  /// A tap on Enzo: a playful look, a different one each time. Ignored while
  /// it is busy listening, thinking or talking.
  void poke() {
    const busy = {
      AvatarMood.listening,
      AvatarMood.thinking,
      AvatarMood.talking,
    };
    if (busy.contains(_mood)) return;
    react(
      _pokes[_pokeCount++ % _pokes.length],
      hold: const Duration(milliseconds: 1600),
    );
  }

  Offset? _gaze;

  /// Where to look, each axis -1…1 (x: left → right, y: up → down), e.g.
  /// `Offset(0, 1)` at an input field below. Null lets Enzo look around on
  /// its own.
  Offset? get gaze => _gaze;
  set gaze(Offset? to) {
    if (to == _gaze) return;
    _gaze = to;
    notifyListeners();
  }

  double? _progress;

  /// A pixel progress bar on the screen: 0–1, or any negative value for
  /// "working on it" without a known amount. Null hides it.
  double? get progress => _progress;
  set progress(double? p) {
    if (p == _progress) return;
    _progress = p;
    notifyListeners();
  }

  AvatarEmote? _emote;
  Duration _emoteHold = Duration.zero;
  int _emoteSeq = 0;

  /// Shows [emote] on the screen for [hold], then the face returns.
  void showEmote(
    AvatarEmote emote, {
    Duration hold = const Duration(milliseconds: 1500),
  }) {
    _emote = emote;
    _emoteHold = hold;
    _emoteSeq++;
    notifyListeners();
  }

  AvatarGesture? _gesture;
  int _gestureSeq = 0;

  void nod() => _doGesture(AvatarGesture.nod);
  void shake() => _doGesture(AvatarGesture.shake);

  void _doGesture(AvatarGesture g) {
    _gesture = g;
    _gestureSeq++;
    notifyListeners();
  }

  int _powerSeq = 0;

  /// An old TV switching on: a line of light that opens into the picture.
  void powerOn() {
    _powerSeq++;
    notifyListeners();
  }

  int _glitchSeq = 0;

  /// A brief burst of static and a jittering picture, for an error.
  void glitch() {
    _glitchSeq++;
    notifyListeners();
  }
}

/// Enzo, Saarthi's face: the team's orange screen-head, drawn in code so
/// every part can move.
///
/// Pass either a fixed [mood] or a [controller]. Sized by [size] (its width;
/// the head keeps the design's 672 × 485 proportions, plus headroom for hops
/// and sparkles).
class SaarthiAvatar extends StatefulWidget {
  const SaarthiAvatar({
    super.key,
    this.size = 96,
    this.mood,
    this.controller,
    this.style = const AvatarStyle(),
    this.semanticLabel = 'Enzo',
    this.animate = true,
  });

  final double size;
  final AvatarMood? mood;
  final AvatarController? controller;
  final AvatarStyle style;
  final String semanticLabel;

  /// False draws a still Enzo (no blinking, bobbing or looking around), for
  /// small repeated uses such as beside each chat reply.
  final bool animate;

  /// Height for a given width: the head's proportions plus room above for a
  /// hop and below for the bob.
  static double heightFor(double width) => width * _Geo.boxH / _Geo.boxW;

  /// How far the head's centre sits above the bottom of the box, at rest.
  /// The box has more room above the head (for hops) than below, so this is
  /// less than half the height; things beside Enzo line up on it.
  static double headCentreFromBottom(double width) =>
      width * (_Geo.padBottom + _Geo.headH / 2) / _Geo.boxW;

  @override
  State<SaarthiAvatar> createState() => _SaarthiAvatarState();
}

class _SaarthiAvatarState extends State<SaarthiAvatar>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _rng = math.Random();
  final _time = ValueNotifier<double>(0);
  bool _still = false;

  // Blink: when the last one started and when the next one will, in seconds
  // of ticker time.
  double _blinkAt = -1;
  double _nextBlink = 2.5;

  // Looking around: one target (each axis -1…1) that the eyes and the head
  // both go to. The eyes dart there first; the head follows a beat later,
  // slower. Each keeps where it started, so a new target mid-turn never makes
  // either jump.
  Offset _lookTarget = Offset.zero, _randomLook = Offset.zero;
  Offset _eyesFrom = Offset.zero, _headFrom = Offset.zero;
  double _lookAt = 0, _nextLook = 1.5;
  static const _eyesTurn = 0.18, _headDelay = 0.08, _headTurn = 0.7;

  AvatarMood _shown = AvatarMood.idle;
  AvatarMood _previous = AvatarMood.idle;
  double _changedAt = 0;

  // One-shot effects: when each started, in ticker seconds (far in the past
  // when never).
  double _emoteAt = -1e9, _gestureAt = -1e9, _powerAt = -1e9, _glitchAt = -1e9;
  AvatarEmote? _emote;
  double _emoteHold = 0;
  AvatarGesture? _gesture;
  int _emoteSeq = 0, _gestureSeq = 0, _powerSeq = 0, _glitchSeq = 0;

  AvatarController? get _c => widget.controller;
  AvatarMood get _mood => _c?.mood ?? widget.mood ?? AvatarMood.idle;

  @override
  void initState() {
    super.initState();
    _shown = _previous = _mood;
    _syncSeqs();
    _c?.addListener(_onController);
    _ticker = createTicker((elapsed) {
      final t = elapsed.inMicroseconds / 1e6;
      if (t >= _nextBlink) {
        _blinkAt = t;
        _nextBlink = t + 2.4 + _rng.nextDouble() * 3.6;
      }
      if (t >= _nextLook) _pickRandomLook(t);
      _daydream(t);
      final want = _desiredLook();
      if (want != _lookTarget) _retarget(want, t);
      _time.value = t;
    });
  }

  /// Takes the controller's one-shot counters as they are now, so effects
  /// fired before this avatar was built don't replay.
  void _syncSeqs() {
    final c = _c;
    if (c == null) return;
    _emoteSeq = c._emoteSeq;
    _gestureSeq = c._gestureSeq;
    _powerSeq = c._powerSeq;
    _glitchSeq = c._glitchSeq;
  }

  void _pickRandomLook(double t) {
    // Back to centre now and then; otherwise somewhere to one side, never so
    // close to the last look that the move is a twitch. Up and down stay
    // smaller than left and right, like a person's.
    final last = _randomLook;
    if (_rng.nextDouble() < 0.25 && last != Offset.zero) {
      _randomLook = Offset.zero;
    } else {
      final side = last.dx > 0
          ? -1.0
          : last.dx < 0
          ? (_rng.nextDouble() < 0.7 ? 1.0 : -1.0)
          : (_rng.nextBool() ? 1.0 : -1.0);
      _randomLook = Offset(
        side * (0.35 + 0.65 * _rng.nextDouble()),
        (_rng.nextDouble() * 2 - 1) * 0.55,
      );
    }
    // Holds longer when idle, flits about while talking.
    _nextLook =
        t +
        (_shown == AvatarMood.talking
            ? 0.7 + _rng.nextDouble() * 1.1
            : 1.6 + _rng.nextDouble() * 3.4);
  }

  /// Left idle long enough, Enzo daydreams for a few seconds, then comes
  /// back. Anything the app does (a new mood, a gaze) wakes it at once,
  /// because the shown mood no longer matches the asked one.
  static const _daydreamAfter = 45.0, _daydreamFor = 8.0;
  void _daydream(double t) {
    if (_mood != AvatarMood.idle) return;
    final since = t - _changedAt;
    if (_shown == AvatarMood.idle && since > _daydreamAfter) {
      _show(AvatarMood.dreamy, t);
    } else if (_shown == AvatarMood.dreamy && since > _daydreamFor) {
      _show(AvatarMood.idle, t);
    }
  }

  void _show(AvatarMood m, double t) {
    _previous = _shown;
    _shown = m;
    _changedAt = t;
  }

  /// Where to look now: where the app asked, else where the mood looks,
  /// else the random look.
  Offset _desiredLook() {
    final asked = _c?.gaze;
    if (asked != null) return asked;
    return switch (_shown) {
      AvatarMood.dreamy => const Offset(0.3, -0.55),
      AvatarMood.shy => const Offset(-0.5, 0.45),
      AvatarMood.wink ||
      AvatarMood.starry ||
      AvatarMood.laughing => Offset.zero,
      AvatarMood.thinking => const Offset(0.55, -0.8),
      AvatarMood.sad => const Offset(-0.15, 0.65),
      AvatarMood.sleepy => const Offset(0, 0.7),
      AvatarMood.serious => Offset.zero,
      AvatarMood.surprised => const Offset(0, -0.15),
      AvatarMood.listening => Offset(_randomLook.dx * 0.3, -0.1),
      _ => _randomLook,
    };
  }

  void _retarget(Offset to, double t) {
    _eyesFrom = _eyesLook(t);
    _headFrom = _headLook(t);
    _lookTarget = to;
    _lookAt = t;
  }

  /// Where the eyes look: a quick dart to the target.
  Offset _eyesLook(double t) {
    final k = ((t - _lookAt) / _eyesTurn).clamp(0.0, 1.0);
    return Offset.lerp(_eyesFrom, _lookTarget, Curves.easeOut.transform(k))!;
  }

  /// Where the head points: the same target, a beat after the eyes and
  /// smoother, so the two always move together.
  Offset _headLook(double t) {
    final k = ((t - _lookAt - _headDelay) / _headTurn).clamp(0.0, 1.0);
    return Offset.lerp(
      _headFrom,
      _lookTarget,
      Curves.easeInOutCubic.transform(k),
    )!;
  }

  /// Reduce Motion stops the clock altogether: a still face, and no frames
  /// scheduled for nothing.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncClock();
  }

  /// Still when asked to be, or under Reduce Motion: the clock stops, so no
  /// frames are scheduled for nothing.
  void _syncClock() {
    _still =
        !widget.animate ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (_still && _ticker.isActive) _ticker.stop();
    if (!_still && !_ticker.isActive) _ticker.start();
  }

  @override
  void didUpdateWidget(SaarthiAvatar old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?.removeListener(_onController);
      widget.controller?.addListener(_onController);
      _syncSeqs();
    }
    if (old.animate != widget.animate) _syncClock();
    if (_mood != _shown) _onController();
  }

  void _onController() {
    final t = _time.value;
    final c = _c;
    var changed = false;
    if (c != null) {
      if (c._emoteSeq != _emoteSeq) {
        _emoteSeq = c._emoteSeq;
        _emote = c._emote;
        _emoteHold = c._emoteHold.inMicroseconds / 1e6;
        _emoteAt = t;
        changed = true;
      }
      if (c._gestureSeq != _gestureSeq) {
        _gestureSeq = c._gestureSeq;
        _gesture = c._gesture;
        _gestureAt = t;
        changed = true;
      }
      if (c._powerSeq != _powerSeq) {
        _powerSeq = c._powerSeq;
        _powerAt = t;
        changed = true;
      }
      if (c._glitchSeq != _glitchSeq) {
        _glitchSeq = c._glitchSeq;
        _glitchAt = t;
        changed = true;
      }
    }
    if (_mood != _shown) {
      _show(_mood, t);
      changed = true;
    }
    // Gaze and progress are read every frame; a rebuild covers Reduce Motion,
    // where no frames tick.
    if (changed || _still) setState(() {});
  }

  @override
  void dispose() {
    _c?.removeListener(_onController);
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: widget.semanticLabel,
      image: widget.semanticLabel.isNotEmpty,
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size(widget.size, SaarthiAvatar.heightFor(widget.size)),
          painter: _AvatarPainter(this),
        ),
      ),
    );
  }
}

/// The design's geometry, in its own units (the Canva group's coordinates).
abstract final class _Geo {
  static const headW = 672.0, headH = 485.0;

  /// Room around the head for hops, sparkles and "z"s.
  static const padX = 40.0, padTop = 90.0, padBottom = 20.0;
  static const boxW = headW + 2 * padX;
  static const boxH = headH + padTop + padBottom;

  static const head = Rect.fromLTRB(36.59, 34.52, 635.41, 450.27);
  static const frameL = Rect.fromLTRB(0.90, 34.52, 36.59, 450.32);
  static const frameR = Rect.fromLTRB(635.41, 34.52, 671.10, 450.32);
  static const frameT = Rect.fromLTRB(36.56, 0.42, 635.37, 34.54);
  static const frameB = Rect.fromLTRB(36.56, 450.29, 635.37, 484.41);
  static const screen = Rect.fromLTRB(82.32, 93.60, 579.51, 319.68);
  static const eyeL = Rect.fromLTRB(153.54, 138.48, 216.11, 274.61);
  static const eyeR = Rect.fromLTRB(445.55, 138.48, 508.12, 274.61);
  static const eyeW = 62.57, eyeH = 136.13;
  static double get eyeCy => eyeL.center.dy;
}

/// Pixel pictures for the screen, one character per cell ("X" = lit).
abstract final class _Pixels {
  static const check = [
    '........XX',
    '.......XX.',
    'XX....XX..',
    '.XX..XX...',
    '..XXXX....',
    '...XX.....',
  ];
  static const exclaim = ['XX', 'XX', 'XX', 'XX', 'XX', '..', 'XX'];
  static const question = [
    '.XXXX.',
    'XX..XX',
    '....XX',
    '...XX.',
    '..XX..',
    '......',
    '..XX..',
  ];
  static const heart = [
    '.XX.XX.',
    'XXXXXXX',
    'XXXXXXX',
    '.XXXXX.',
    '..XXX..',
    '...X...',
  ];
  static const sleep = ['XXXXX', '...X.', '..X..', '.X...', 'XXXXX'];

  // ── Eyes ──
  /// A four-point star.
  static const star = [
    '......X......',
    '......X......',
    '......X......',
    '.....XXX.....',
    '....XXXXX....',
    '...XXXXXXX...',
    'XXXXXXXXXXXXX',
    '...XXXXXXX...',
    '....XXXXX....',
    '.....XXX.....',
    '......X......',
    '......X......',
    '......X......',
  ];

  /// "^".
  static const chevron = [
    '.....X.....',
    '....XXX....',
    '...XXXXX...',
    '..XXX.XXX..',
    '.XXX...XXX.',
    'XXX.....XXX',
  ];

  /// ">": the left eye squeezed shut, pointing in toward the nose.
  static const shutLeft = [
    'XXX.....',
    '.XXXX...',
    '...XXXX.',
    '.....XXX',
    '...XXXX.',
    '.XXXX...',
    'XXX.....',
  ];

  /// "<": the right eye squeezed shut.
  static const shutRight = [
    '.....XXX',
    '...XXXX.',
    '.XXXX...',
    'XXX.....',
    '.XXXX...',
    '...XXXX.',
    '.....XXX',
  ];

  /// "⌒": closed and smiling.
  static const arc = [
    '....XXXXX....',
    '..XXXXXXXXX..',
    '.XXXX...XXXX.',
    'XXX.......XXX',
    'XX.........XX',
  ];

  /// "◡": closed and at peace.
  static const arcDown = [
    'XX.........XX',
    'XXX.......XXX',
    '.XXXX...XXXX.',
    '..XXXXXXXXX..',
    '....XXXXX....',
  ];

  static const bubble = ['.XX.', 'X..X', 'X..X', '.XX.'];

  static List<String> of(AvatarEmote e) => switch (e) {
    AvatarEmote.check => check,
    AvatarEmote.exclaim => exclaim,
    AvatarEmote.question => question,
    AvatarEmote.heart => heart,
    AvatarEmote.sleep => sleep,
  };

  /// Draws [rows] centred on [c], each cell [cell] units square, or squashed
  /// to [sy] of its height (a blink).
  static void draw(
    Canvas canvas,
    List<String> rows,
    Offset c,
    double cell,
    Paint p, {
    double sy = 1,
  }) {
    final cellH = cell * sy;
    final w = rows.first.length * cell, h = rows.length * cellH;
    final left = c.dx - w / 2, top = c.dy - h / 2;
    // One path for the whole picture: separate rects leave hairline seams
    // between neighbouring cells where their antialiased edges meet.
    final path = Path();
    for (var y = 0; y < rows.length; y++) {
      for (var x = 0; x < rows[y].length; x++) {
        if (rows[y][x] == 'X') {
          path.addRect(
            Rect.fromLTWH(left + x * cell, top + y * cellH, cell, cellH),
          );
        }
      }
    }
    canvas.drawPath(path, p);
  }
}

class _AvatarPainter extends CustomPainter {
  _AvatarPainter(this.s) : super(repaint: s._time);

  final _SaarthiAvatarState s;

  AvatarStyle get style => s.widget.style;
  AvatarMood get mood => s._shown;
  bool get still => s._still;

  @override
  void paint(Canvas canvas, Size size) {
    final t = still ? 0.0 : s._time.value;
    final scale = size.width / _Geo.boxW;
    canvas.scale(scale);
    canvas.translate(_Geo.padX, _Geo.padTop);

    // ── Whole-head motion ─────────────────────────────────────────────────
    final since = t - s._changedAt;
    var dy = 0.0, yaw = 0.0, pitch = 0.0, roll = 0.0, squash = 1.0;
    if (!still) {
      dy = math.sin(t * 2.1) * 6; // bob
      squash = 1 + math.sin(t * 2.1 + 1.2) * 0.008; // breathe
      switch (mood) {
        case AvatarMood.happy:
          dy -= _bounce(since, 22);
        case AvatarMood.joy:
          dy -= _bounce(since, 34, period: 0.36, repeats: 2);
        case AvatarMood.celebrate:
          dy -= _bounce(since, 70, period: 0.55, repeats: 3);
        case AvatarMood.surprised:
          dy -= _bounce(since, 26, period: 0.22);
        case AvatarMood.serious:
          dy *= 0.3; // steady
        case AvatarMood.sleepy:
          dy = math.sin(t * 1.1) * 4 + 8;
        case AvatarMood.starry:
          dy -= _bounce(since, 30, period: 0.34, repeats: 2);
        case AvatarMood.cheerful:
          dy -= _bounce(since, 24);
        case AvatarMood.wink:
          dy -= _bounce(since, 12, period: 0.3);
        case AvatarMood.laughing:
          dy -= math.sin(t * 13).abs() * 9; // giggling
        case AvatarMood.dreamy:
          dy = math.sin(t * 1.2) * 7;
        case AvatarMood.content:
          dy = math.sin(t * 1.5) * 5;
        default:
          break;
      }
      // Turned and tilted toward where it's looking. A positive yaw brings
      // the right edge forward, so the face points left: looking right is a
      // negative yaw. Looking down tips the top edge forward.
      final head = s._headLook(t);
      yaw = -head.dx * 0.4;
      pitch = head.dy * 0.26;
      // Mood wiggles on top, easing out of the last mood's.
      final k = Curves.easeInOut.transform((since / 0.35).clamp(0.0, 1.0));
      yaw +=
          _wiggleFor(s._previous, since) * (1 - k) +
          _wiggleFor(mood, since) * k;
      roll = _rollFor(s._previous, t) * (1 - k) + _rollFor(mood, t) * k;
      // Gestures.
      final g = t - s._gestureAt;
      if (g >= 0 && g < 0.75) {
        final env = 1 - g / 0.75;
        switch (s._gesture) {
          case AvatarGesture.nod:
            pitch += math.sin(g / 0.75 * math.pi * 4) * 0.2 * env;
          case AvatarGesture.shake:
            yaw += math.sin(g / 0.75 * math.pi * 5) * 0.24 * env;
          case null:
            break;
        }
      }
    }

    canvas.save();
    // Bob and breathe in the screen's plane, about the bottom centre.
    final pivot = Offset(_Geo.headW / 2, _Geo.headH);
    canvas.translate(pivot.dx, pivot.dy + dy);
    canvas.scale(1 / squash, squash);
    canvas.translate(-pivot.dx, -pivot.dy);

    // A soft shadow, so the white frame still separates from a light
    // background (the design was drawn on a near-black slide). Drawn before
    // the turn: it stays on the "ground" while the head turns.
    // It slides a little opposite the turn, as the box's body swings round.
    canvas.drawRect(
      Rect.fromLTRB(
        20,
        40,
        _Geo.headW - 20,
        _Geo.headH + 14,
      ).shift(Offset(-yaw * 25, 0)),
      Paint()
        ..color = const Color(0x2E000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22),
    );

    // ── The turn and tilt: rotations about the head's centre, in
    // perspective, so the far edges narrow and the near ones grow.
    final c = _Geo.head.center;
    canvas.translate(c.dx, c.dy);
    canvas.transform(
      (Matrix4.identity()
            ..setEntry(3, 2, _perspective)
            ..rotateY(yaw)
            ..rotateX(pitch)
            ..rotateZ(roll))
          .storage,
    );
    canvas.translate(-c.dx, -c.dy);

    // ── Head: a slim box ──────────────────────────────────────────────────
    // Back to front, so nearer faces cover farther ones. The shell's sides
    // run back from the front edges; the ones turned toward the viewer show,
    // the rest end up behind the front face.
    _shell(canvas, yaw, pitch);

    // The screen sits in a shallow well behind the front, so the face slides
    // against the orange as the head turns.
    canvas.save();
    canvas.transform(Matrix4.translationValues(0, 0, _recess).storage);
    canvas.drawRect(_Geo.screen, Paint()..color = _screenColor());
    canvas.save();
    canvas.clipRect(_powerClip(t));
    _screenGlow(canvas, t);
    _screenContent(canvas, t, since);
    _progressBar(canvas, t);
    _glitch(canvas, t);
    canvas.restore();
    _powerLine(canvas, t);
    canvas.restore();
    _well(canvas, yaw, pitch);

    // The front: orange with the screen's opening, then the white frame.
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(_Geo.head)
        ..addRect(_Geo.screen),
      Paint()..color = style.head,
    );
    final frame = Paint()..color = style.frame;
    for (final r in [_Geo.frameL, _Geo.frameR, _Geo.frameT, _Geo.frameB]) {
      canvas.drawRect(r, frame);
    }
    canvas.restore();

    _extras(canvas, t, since);
  }

  /// Dimmer and bluer while asleep.
  Color _screenColor() => mood == AvatarMood.sleepy
      ? Color.lerp(style.screen, const Color(0xFF0A1830), 0.6)!
      : style.screen;

  // ── Screen content: an emote, or the face ──────────────────────────────
  void _screenContent(Canvas canvas, double t, double since) {
    final e = t - s._emoteAt;
    final emote = s._emote;
    final hold = s._emoteHold;
    if (emote != null && e >= 0 && e < hold && !still) {
      // A channel switch: the face folds to a line (0.1 s), the picture pops
      // in, then folds away again in the last 0.12 s.
      const fold = 0.1, out = 0.12;
      if (e < fold) {
        _face(canvas, t, since, open: 1 - e / fold);
        return;
      }
      final k = e < hold - out ? 1.0 : (hold - e) / out;
      final pop = e - fold < 0.16
          ? Curves.easeOutBack.transform(((e - fold) / 0.16).clamp(0.0, 1.0))
          : 1.0;
      _emoteArt(canvas, emote, scale: pop * k, t: t);
      return;
    }
    // Re-opening after an emote.
    final after = e - hold;
    final open = emote != null && after >= 0 && after < 0.1 ? after / 0.1 : 1.0;
    _face(canvas, t, since, open: open);
  }

  void _emoteArt(
    Canvas canvas,
    AvatarEmote e, {
    required double scale,
    required double t,
  }) {
    final p = Paint()
      ..color = e == AvatarEmote.heart ? style.blush : style.eyes;
    final beat = e == AvatarEmote.heart ? 1 + math.sin(t * 9) * 0.05 : 1.0;
    final c = _Geo.screen.center + Offset(0, e == AvatarEmote.check ? 4 : 0);
    _Pixels.draw(canvas, _Pixels.of(e), c, 25 * scale * beat, p);
  }

  /// The eyes (and brows, mouth, blush) for the current mood. [open] squashes
  /// them toward a line, for the emote's channel switch.
  void _face(Canvas canvas, double t, double since, {double open = 1}) {
    final paint = Paint()..color = style.eyes;
    final look = still ? Offset.zero : s._eyesLook(t);
    final dx = look.dx * 34, dy = look.dy * 24;
    final cy = _Geo.eyeCy + dy;
    final xs = [_Geo.eyeL.center.dx + dx, _Geo.eyeR.center.dx + dx];

    // Blink: 0.16 s, eyes shut at the midpoint.
    final sinceBlink = t - s._blinkAt;
    final blinkOpen = !still && sinceBlink >= 0 && sinceBlink < 0.16
        ? 1 - math.sin(math.pi * sinceBlink / 0.16) * 0.92
        : 1.0;
    final b = blinkOpen * open;
    final lvl =
        s._c?.level ?? (0.5 + 0.5 * math.sin(t * 7.3) * math.sin(t * 3.1));

    Rect eye(double x, {double w = 1, double h = 1, double y = 0}) =>
        Rect.fromCenter(
          center: Offset(x, cy + y),
          width: _Geo.eyeW * w,
          height: _Geo.eyeH * h * b,
        );

    switch (mood) {
      case AvatarMood.happy:
        for (final x in xs) {
          _smileEye(canvas, Offset(x, cy - 6), paint, size: 1, open: open);
        }
      case AvatarMood.joy || AvatarMood.celebrate:
        for (final x in xs) {
          _smileEye(canvas, Offset(x, cy - 12), paint, size: 1.3, open: open);
        }
        _blush(canvas, xs, cy + 52);
        _twinkles(canvas, t);
      case AvatarMood.love:
        final beat = 1 + math.sin(t * 7) * 0.08;
        for (final x in xs) {
          _Pixels.draw(
            canvas,
            _Pixels.heart,
            Offset(x, cy - 4),
            13 * beat * open,
            Paint()..color = style.blush,
          );
        }
        _blush(canvas, xs, cy + 58);
      case AvatarMood.serious:
        for (final x in xs) {
          canvas.drawRect(eye(x, h: 0.46, y: 18), paint);
          // A flat brow, close above the eye.
          canvas.drawRect(
            Rect.fromCenter(
              center: Offset(x, cy - 34),
              width: _Geo.eyeW + 26,
              height: 16 * open,
            ),
            paint,
          );
        }
      case AvatarMood.surprised:
        for (final x in xs) {
          canvas.drawRect(eye(x, w: 1.18, h: 1.12, y: -10), paint);
        }
        _roundMouth(canvas, Offset(_Geo.screen.center.dx + dx, 292), paint);
      case AvatarMood.sad:
        for (final (i, x) in xs.indexed) {
          _droopEye(
            canvas,
            Offset(x, cy + 20),
            w: 0.9,
            h: 0.5 * b,
            outerIsLeft: i == 0,
            paint: paint,
          );
        }
        _tear(canvas, Offset(xs[1] + 18, cy + 60), t);
        _frown(canvas, Offset(_Geo.screen.center.dx + dx, 296), paint);
      case AvatarMood.curious:
        canvas.drawRect(eye(xs[0], h: 0.86, y: 8), paint);
        canvas.drawRect(eye(xs[1], w: 1.1, h: 1.18, y: -8), paint);
        // One raised brow over the bigger eye.
        final brow = Path()
          ..moveTo(xs[1] - 44, cy - 92)
          ..lineTo(xs[1] + 44, cy - 104)
          ..lineTo(xs[1] + 44, cy - 88)
          ..lineTo(xs[1] - 44, cy - 76)
          ..close();
        canvas.drawPath(brow, paint);
      case AvatarMood.concerned:
        for (final (i, x) in xs.indexed) {
          _droopEye(
            canvas,
            Offset(x, cy + 10),
            w: 0.92,
            h: 0.62 * b,
            outerIsLeft: i == 0,
            paint: paint,
          );
        }
      case AvatarMood.sleepy:
        for (final x in xs) {
          canvas.drawRect(
            Rect.fromCenter(
              center: Offset(x, cy + 38),
              width: _Geo.eyeW + 14,
              height: 16 * open,
            ),
            paint,
          );
        }
      case AvatarMood.thinking:
        for (final x in xs) {
          canvas.drawRect(eye(x, h: 0.72), paint);
        }
        _thinkingDots(canvas, t, dx);
      case AvatarMood.listening:
        final grow = 1.04 + 0.08 * lvl;
        for (final x in xs) {
          canvas.drawRect(eye(x, w: 1.08, h: grow), paint);
        }
      case AvatarMood.talking:
        for (final x in xs) {
          canvas.drawRect(eye(x, h: 0.86, y: -14), paint);
        }
        _mouth(canvas, t, dx, paint);
      case AvatarMood.starry:
        for (final (i, x) in xs.indexed) {
          // The two stars swell in turn, like a twinkle.
          final pulse = still ? 1.0 : 1 + 0.08 * math.sin(t * 6 + i * math.pi);
          _Pixels.draw(
            canvas,
            _Pixels.star,
            Offset(x, cy - 4),
            11 * pulse * open,
            paint,
            sy: blinkOpen,
          );
        }
        _twinkles(canvas, t);
      case AvatarMood.cheerful:
        for (final x in xs) {
          _Pixels.draw(
            canvas,
            _Pixels.chevron,
            Offset(x, cy - 8),
            13 * open,
            paint,
          );
        }
      case AvatarMood.wink:
        // The open eye stays open; the other shuts into a "<" a beat in.
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset(xs[0], cy),
            width: _Geo.eyeW,
            height: _Geo.eyeH * open,
          ),
          paint,
        );
        const shut = 0.12;
        if (!still && since < shut) {
          canvas.drawRect(
            Rect.fromCenter(
              center: Offset(xs[1], cy),
              width: _Geo.eyeW,
              height: _Geo.eyeH * (1 - since / shut) * open,
            ),
            paint,
          );
        } else {
          _Pixels.draw(
            canvas,
            _Pixels.shutRight,
            Offset(xs[1], cy),
            14 * open,
            paint,
          );
        }
      case AvatarMood.laughing:
        // Squeezed tighter with each giggle.
        final squeeze = still ? 1.0 : 1 - 0.14 * math.sin(t * 13).abs();
        _Pixels.draw(
          canvas,
          _Pixels.shutLeft,
          Offset(xs[0], cy),
          14 * open,
          paint,
          sy: squeeze,
        );
        _Pixels.draw(
          canvas,
          _Pixels.shutRight,
          Offset(xs[1], cy),
          14 * open,
          paint,
          sy: squeeze,
        );
      case AvatarMood.shy:
        for (final x in xs) {
          _Pixels.draw(
            canvas,
            _Pixels.arc,
            Offset(x, cy + 2),
            11 * open,
            paint,
          );
        }
        _blush(canvas, xs, cy + 56, size: 1.6);
      case AvatarMood.content:
        for (final x in xs) {
          _Pixels.draw(
            canvas,
            _Pixels.arc,
            Offset(x, cy - 4),
            11 * open,
            paint,
          );
        }
      case AvatarMood.dreamy:
        for (final x in xs) {
          _Pixels.draw(
            canvas,
            _Pixels.arcDown,
            Offset(x, cy + 14),
            11 * open,
            paint,
          );
        }
        _bubbles(canvas, Offset(xs[1] + 40, cy - 20), t);
      case AvatarMood.idle:
        // Eyes re-open into place after another mood: a quick stretch.
        final settle =
            1 + 0.08 * _fade(since, 0.25) * (s._previous == mood ? 0 : 1);
        for (final x in xs) {
          canvas.drawRect(eye(x, h: settle), paint);
        }
    }
  }

  /// "∩": a closed, smiling eye built from pixel bars, like the drawing.
  void _smileEye(
    Canvas canvas,
    Offset c,
    Paint paint, {
    required double size,
    double open = 1,
  }) {
    final w = (_Geo.eyeW + 44) * size, bar = 28.0 * size, leg = 60.0 * size;
    final h = open;
    canvas.drawRect(
      Rect.fromLTWH(c.dx - w / 2 + bar, c.dy - bar * h, w - 2 * bar, bar * h),
      paint,
    );
    canvas.drawRect(
      Rect.fromLTWH(c.dx - w / 2, c.dy - bar / 2 * h, bar, leg * h),
      paint,
    );
    canvas.drawRect(
      Rect.fromLTWH(c.dx + w / 2 - bar, c.dy - bar / 2 * h, bar, leg * h),
      paint,
    );
  }

  /// A shorter eye whose outer top corner droops, as when worried or sad.
  /// (The two read apart by where the eyes sit and where Enzo looks.)
  void _droopEye(
    Canvas canvas,
    Offset c, {
    required double w,
    required double h,
    required bool outerIsLeft,
    required Paint paint,
  }) {
    final ww = _Geo.eyeW * w, hh = _Geo.eyeH * h;
    final l = c.dx - ww / 2, r = c.dx + ww / 2;
    final top = c.dy - hh / 2, bottom = c.dy + hh / 2;
    final drop = math.min(30.0, hh * 0.4);
    final path = Path()
      ..moveTo(l, outerIsLeft ? top + drop : top)
      ..lineTo(r, outerIsLeft ? top : top + drop)
      ..lineTo(r, bottom)
      ..lineTo(l, bottom)
      ..close();
    canvas.drawPath(path, paint);
  }

  void _blush(Canvas canvas, List<double> xs, double y, {double size = 1}) {
    final p = Paint()..color = style.blush.withValues(alpha: 0.85);
    for (final x in xs) {
      for (final o in [-26.0, 0.0, 26.0]) {
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset(x + o * size, y),
            width: 16 * size,
            height: 10 * size,
          ),
          p,
        );
      }
    }
  }

  /// Little pixel stars twinkling in the screen's corners.
  void _twinkles(Canvas canvas, double t) {
    if (still) return;
    const spots = [Offset(120, 124), Offset(540, 130), Offset(330, 112)];
    for (final (i, o) in spots.indexed) {
      final on = math.sin(t * 5 + i * 2.1);
      if (on < 0.2) continue;
      final p = Paint()..color = style.eyes.withValues(alpha: on);
      canvas.drawRect(Rect.fromCenter(center: o, width: 8, height: 22), p);
      canvas.drawRect(Rect.fromCenter(center: o, width: 22, height: 8), p);
    }
  }

  /// Two pixel bubbles rising from [from] while daydreaming, growing as they
  /// go and fading out near the top of the screen.
  void _bubbles(Canvas canvas, Offset from, double t) {
    for (var i = 0; i < 2; i++) {
      final k = still ? 0.15 + i * 0.5 : (t * 0.3 + i * 0.5) % 1.0;
      final fade = k < 0.75 ? 1.0 : (1 - k) / 0.25;
      _Pixels.draw(
        canvas,
        _Pixels.bubble,
        from + Offset(k * 24, -k * 80),
        6 + 5 * k,
        Paint()..color = style.eyes.withValues(alpha: fade),
      );
    }
  }

  void _roundMouth(Canvas canvas, Offset c, Paint paint) {
    // A small pixel "o".
    const u = 17.0;
    for (final r in [
      Rect.fromLTWH(c.dx - u, c.dy - 2 * u, 2 * u, u),
      Rect.fromLTWH(c.dx - u, c.dy + u, 2 * u, u),
      Rect.fromLTWH(c.dx - 2 * u, c.dy - u, u, 2 * u),
      Rect.fromLTWH(c.dx + u, c.dy - u, u, 2 * u),
    ]) {
      canvas.drawRect(r, paint);
    }
  }

  /// A small pixel frown: an upside-down "U".
  void _frown(Canvas canvas, Offset c, Paint paint) {
    const w = 84.0, bar = 12.0, leg = 18.0;
    canvas.drawRect(
      Rect.fromLTWH(c.dx - w / 2 + bar, c.dy - bar, w - 2 * bar, bar),
      paint,
    );
    canvas.drawRect(
      Rect.fromLTWH(c.dx - w / 2, c.dy - bar / 2, bar, leg),
      paint,
    );
    canvas.drawRect(
      Rect.fromLTWH(c.dx + w / 2 - bar, c.dy - bar / 2, bar, leg),
      paint,
    );
  }

  /// A pixel tear that slides down and fades, every couple of seconds.
  void _tear(Canvas canvas, Offset from, double t) {
    if (still) return;
    final k = (t * 0.45) % 1.0;
    if (k > 0.6) return;
    final y = from.dy + k / 0.6 * 70;
    canvas.drawRect(
      Rect.fromCenter(center: Offset(from.dx, y), width: 14, height: 20),
      Paint()..color = style.eyes.withValues(alpha: 1 - k / 0.6),
    );
  }

  void _mouth(Canvas canvas, double t, double dx, Paint paint) {
    final lvl =
        s._c?.level ??
        (0.35 +
            0.65 * (0.5 + 0.5 * math.sin(t * 13) * math.sin(t * 5.3)).abs());
    final w = 70 + 70 * lvl, h = 10 + 28 * lvl;
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(_Geo.screen.center.dx + dx, 285 - h / 2 + 12),
        width: w,
        height: h,
      ),
      paint,
    );
  }

  void _thinkingDots(Canvas canvas, double t, double dx) {
    if (s._c?.progress != null) return; // the progress bar says it instead
    final midX = _Geo.screen.center.dx + dx * 0.5;
    for (var i = 0; i < 3; i++) {
      final on = ((t * 3).floor() % 4) > i;
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(midX - 44 + i * 44, 292),
          width: 20,
          height: 20,
        ),
        Paint()..color = style.eyes.withValues(alpha: on ? 1 : 0.25),
      );
    }
  }

  /// A pixel bar along the bottom of the screen: filled to the progress, or
  /// a block of light sweeping back and forth while the amount is unknown.
  void _progressBar(Canvas canvas, double t) {
    final p = s._c?.progress;
    if (p == null) return;
    const blocks = 14, gap = 6.0, h = 16.0, y = 290.0;
    final left = _Geo.screen.left + 54, right = _Geo.screen.right - 54;
    final w = (right - left - gap * (blocks - 1)) / blocks;
    final lit = <int>{};
    if (p >= 0) {
      for (var i = 0; i < (p.clamp(0, 1) * blocks).round(); i++) {
        lit.add(i);
      }
    } else {
      final pos = (math.sin(t * 2.6) * 0.5 + 0.5) * (blocks - 4);
      for (var i = 0; i < 4; i++) {
        lit.add(pos.round() + i);
      }
    }
    for (var i = 0; i < blocks; i++) {
      canvas.drawRect(
        Rect.fromLTWH(left + i * (w + gap), y - h / 2, w, h),
        Paint()
          ..color = style.eyes.withValues(alpha: lit.contains(i) ? 1 : 0.2),
      );
    }
  }

  void _screenGlow(Canvas canvas, double t) {
    if (mood != AvatarMood.listening) return;
    final pulse = 0.5 + 0.5 * math.sin(t * 5);
    canvas.drawRect(
      _Geo.screen,
      Paint()
        ..shader = RadialGradient(
          colors: [
            style.eyes.withValues(alpha: 0.10 + 0.08 * pulse),
            style.eyes.withValues(alpha: 0),
          ],
        ).createShader(_Geo.screen),
    );
  }

  // ── Power-on ───────────────────────────────────────────────────────────
  static const _powerLineTime = 0.18, _powerOpenTime = 0.3;

  /// While switching on, the picture opens from a line at the middle.
  Rect _powerClip(double t) {
    final e = t - s._powerAt;
    if (still || e < 0 || e >= _powerLineTime + _powerOpenTime) {
      return _Geo.screen;
    }
    if (e < _powerLineTime) return Rect.zero;
    final k = Curves.easeOutCubic.transform(
      (e - _powerLineTime) / _powerOpenTime,
    );
    return Rect.fromCenter(
      center: _Geo.screen.center,
      width: _Geo.screen.width,
      height: math.max(4, _Geo.screen.height * k),
    );
  }

  /// The line of light that grows across the screen before it opens.
  void _powerLine(Canvas canvas, double t) {
    final e = t - s._powerAt;
    if (still || e < 0 || e >= _powerLineTime + 0.08) return;
    final k = Curves.easeOut.transform((e / _powerLineTime).clamp(0.0, 1.0));
    final fadeOut = e > _powerLineTime ? 1 - (e - _powerLineTime) / 0.08 : 1.0;
    final line = Rect.fromCenter(
      center: _Geo.screen.center,
      width: _Geo.screen.width * k,
      height: 8,
    );
    canvas.drawRect(
      line.inflate(10),
      Paint()
        ..color = style.eyes.withValues(alpha: 0.35 * fadeOut)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );
    canvas.drawRect(
      line,
      Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: fadeOut),
    );
  }

  // ── Glitch ─────────────────────────────────────────────────────────────
  void _glitch(Canvas canvas, double t) {
    final e = t - s._glitchAt;
    if (still || e < 0 || e >= 0.45) return;
    // A new pattern every 40 ms, the same within a step.
    final r = math.Random((e * 25).floor() + s._glitchSeq * 97);
    // Bands of light shoved across the picture.
    for (var i = 0; i < 4; i++) {
      final y = _Geo.screen.top + r.nextDouble() * _Geo.screen.height;
      final h = 6 + r.nextDouble() * 18;
      final x = _Geo.screen.left + r.nextDouble() * _Geo.screen.width * 0.6;
      canvas.drawRect(
        Rect.fromLTWH(x, y, 60 + r.nextDouble() * 200, h),
        Paint()
          ..color = (r.nextBool() ? style.eyes : style.head).withValues(
            alpha: 0.55,
          ),
      );
    }
    // Static.
    final dot = Paint()..color = const Color(0x80FFFFFF);
    for (var i = 0; i < 40; i++) {
      canvas.drawRect(
        Rect.fromLTWH(
          _Geo.screen.left + r.nextDouble() * _Geo.screen.width,
          _Geo.screen.top + r.nextDouble() * _Geo.screen.height,
          6,
          6,
        ),
        dot,
      );
    }
  }

  // ── Outside the head: sparkles and "z"s ─────────────────────────────────
  void _extras(Canvas canvas, double t, double since) {
    if (still) return;
    if (mood == AvatarMood.celebrate) {
      final fade = _fade(since, 2.2);
      if (fade <= 0) return;
      const spots = [
        Offset(-10, 60),
        Offset(690, 40),
        Offset(60, -60),
        Offset(610, -50),
        Offset(-20, 300),
        Offset(700, 280),
        Offset(336, -80),
      ];
      for (final (i, o) in spots.indexed) {
        final pop = (math.sin(t * 6 + i * 1.7) * 0.5 + 0.5);
        final sz = (10 + 14 * pop) * fade;
        final c = (i.isEven ? style.eyes : style.head).withValues(alpha: fade);
        _pixelSpark(canvas, o, sz, Paint()..color = c);
      }
    }
    if (mood == AvatarMood.sleepy) {
      for (var i = 0; i < 3; i++) {
        final phase = (t * 0.4 + i / 3) % 1;
        final o = Offset(560 + phase * 70 + i * 6, 10 - phase * 90);
        _pixelZ(
          canvas,
          o,
          14 + 10 * phase,
          Paint()..color = style.eyes.withValues(alpha: 1 - phase),
        );
      }
    }
  }

  /// A plus-shaped pixel sparkle.
  void _pixelSpark(Canvas canvas, Offset c, double sz, Paint p) {
    canvas.drawRect(Rect.fromCenter(center: c, width: sz, height: sz * 3), p);
    canvas.drawRect(Rect.fromCenter(center: c, width: sz * 3, height: sz), p);
  }

  /// A "z" from three pixel bars.
  void _pixelZ(Canvas canvas, Offset o, double sz, Paint p) {
    final b = sz * 0.28;
    canvas.drawRect(Rect.fromLTWH(o.dx, o.dy, sz, b), p);
    canvas.drawRect(Rect.fromLTWH(o.dx, o.dy + sz - b, sz, b), p);
    final path = Path()
      ..moveTo(o.dx + sz - b, o.dy + b)
      ..lineTo(o.dx + sz, o.dy + b)
      ..lineTo(o.dx + b, o.dy + sz - b)
      ..lineTo(o.dx, o.dy + sz - b)
      ..close();
    canvas.drawPath(path, p);
  }

  /// Extra left-right movement a mood adds on top of where Enzo is looking.
  double _wiggleFor(AvatarMood m, double since) => switch (m) {
    AvatarMood.happy => math.sin(since * 6) * 0.3 * _fade(since, 1.2),
    AvatarMood.joy => math.sin(since * 8) * 0.32 * _fade(since, 1.4),
    AvatarMood.celebrate => math.sin(since * 8) * 0.45 * _fade(since, 1.8),
    AvatarMood.surprised => math.sin(since * 30) * 0.06 * _fade(since, 0.3),
    AvatarMood.listening => 0.12,
    AvatarMood.cheerful => math.sin(since * 6) * 0.26 * _fade(since, 1.2),
    AvatarMood.starry => math.sin(since * 7) * 0.2 * _fade(since, 1.0),
    AvatarMood.laughing => math.sin(since * 20) * 0.05,
    _ => 0,
  };

  /// How far a mood tips the head sideways, in the screen's plane.
  static double _rollFor(AvatarMood m, double t) => switch (m) {
    AvatarMood.wink => -0.09,
    AvatarMood.shy => 0.07 + math.sin(t * 1.4) * 0.02,
    AvatarMood.dreamy => math.sin(t * 0.9) * 0.05,
    AvatarMood.content => math.sin(t * 1.5) * 0.03,
    AvatarMood.laughing => math.sin(t * 13) * 0.02,
    _ => 0,
  };

  /// How strong the perspective is (1 / viewing distance, in design units).
  /// A close viewer (1 / 1100 used to be here) sees a turned box's near side
  /// almost edge-on, so the head looked flat; from farther away the side
  /// shows, and the far edge still narrows.
  static const _perspective = 1 / 2400;

  /// How deep the head is, front to back, in design units: a slim box, about
  /// a fifth of its width.
  static const _depth = 130.0;

  /// How far the screen sits behind the front face.
  static const _recess = 18.0;

  /// How lit a face with outward normal (nx, ny, nz) is once the head is
  /// turned by [yaw] and [pitch], from 0 (in shadow) to about 0.9.
  ///
  /// The normal goes through the same rotations as the canvas (pitch first,
  /// then yaw). The light is above, to the left and in front: y points down
  /// and -z toward the viewer.
  static double _lit(
    double nx,
    double ny,
    double nz,
    double yaw,
    double pitch,
  ) {
    final cp = math.cos(pitch), sp = math.sin(pitch);
    final cy = math.cos(yaw), sy = math.sin(yaw);
    final y1 = ny * cp - nz * sp;
    final z1 = ny * sp + nz * cp;
    final x2 = nx * cy + z1 * sy;
    final z2 = -nx * sy + z1 * cy;
    const lx = -0.45, ly = -0.7, lz = -0.55;
    return math.max(0, x2 * lx + y1 * ly + z2 * lz);
  }

  /// A face's colour from its base [color] and how lit it is.
  static Color _shade(Color color, double lit) => Color.lerp(
    Color.lerp(color, const Color(0xFF1B2333), 0.62)!,
    color,
    (0.28 + 0.8 * lit).clamp(0.0, 1.0),
  )!;

  /// A paint for a face running [length] back from the front, darkening a
  /// little toward the back so the depth reads. [vertical] runs the gradient
  /// down the face's local y instead of x.
  static Paint _facePaint(Color c, double length, {bool vertical = false}) =>
      Paint()
        ..shader =
            LinearGradient(
              begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
              end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
              colors: [c, Color.lerp(c, const Color(0xFF000000), 0.18)!],
            ).createShader(
              vertical
                  ? Rect.fromLTWH(0, 0, 1, length)
                  : Rect.fromLTWH(0, 0, length, 1),
            );

  /// A face standing at x, from [top] to [bottom], running [depth] back from
  /// z = 0, facing left (nx -1) or right (nx 1).
  void _sideFace(
    Canvas canvas,
    double x,
    double top,
    double bottom,
    double nx,
    Color base,
    double yaw,
    double pitch, {
    double depth = _depth,
  }) {
    canvas.save();
    canvas.translate(x, 0);
    // Turns the face's local x axis into depth (away from the viewer).
    canvas.transform(Matrix4.rotationY(-math.pi / 2).storage);
    canvas.drawRect(
      Rect.fromLTRB(0, top, depth, bottom),
      _facePaint(_shade(base, _lit(nx, 0, 0, yaw, pitch)), depth),
    );
    canvas.restore();
  }

  /// A face lying at y, from [left] to [right], running [depth] back,
  /// facing up (ny -1) or down (ny 1).
  void _capFace(
    Canvas canvas,
    double y,
    double left,
    double right,
    double ny,
    Color base,
    double yaw,
    double pitch, {
    double depth = _depth,
  }) {
    canvas.save();
    canvas.translate(0, y);
    // Turns the face's local y axis into depth.
    canvas.transform(Matrix4.rotationX(math.pi / 2).storage);
    canvas.drawRect(
      Rect.fromLTRB(left, 0, right, depth),
      _facePaint(
        _shade(base, _lit(0, ny, 0, yaw, pitch)),
        depth,
        vertical: true,
      ),
    );
    canvas.restore();
  }

  /// The box's outside. The frame's corners are notched (the design's pixel
  /// rounding), so each corner has two small faces of its own; without them
  /// the turned box would show gaps at its corners.
  void _shell(Canvas canvas, double yaw, double pitch) {
    final c = style.frame;
    const l = _Geo.frameL, r = _Geo.frameR, t = _Geo.frameT, b = _Geo.frameB;
    // Corner notches first: the main faces may overlap their edges.
    _sideFace(canvas, t.left, t.top, l.top, -1, c, yaw, pitch);
    _capFace(canvas, l.top, l.left, t.left, -1, c, yaw, pitch);
    _sideFace(canvas, t.right, t.top, r.top, 1, c, yaw, pitch);
    _capFace(canvas, r.top, t.right, r.right, -1, c, yaw, pitch);
    _sideFace(canvas, b.left, l.bottom, b.bottom, -1, c, yaw, pitch);
    _capFace(canvas, l.bottom, l.left, b.left, 1, c, yaw, pitch);
    _sideFace(canvas, b.right, r.bottom, b.bottom, 1, c, yaw, pitch);
    _capFace(canvas, r.bottom, b.right, r.right, 1, c, yaw, pitch);
    // The four long faces.
    _sideFace(canvas, l.left, l.top, l.bottom, -1, c, yaw, pitch);
    _sideFace(canvas, r.right, r.top, r.bottom, 1, c, yaw, pitch);
    _capFace(canvas, t.top, t.left, t.right, -1, c, yaw, pitch);
    _capFace(canvas, b.bottom, b.left, b.right, 1, c, yaw, pitch);
  }

  /// The screen's well: four short walls from the front face back to the
  /// recessed screen. Their inner sides face the opening, so the top wall
  /// faces down and the left wall faces right. Walls turned away land behind
  /// the front face, which is drawn after.
  void _well(Canvas canvas, double yaw, double pitch) {
    final c = Color.lerp(style.head, const Color(0xFF000000), 0.25)!;
    const sc = _Geo.screen;
    _capFace(
      canvas,
      sc.top,
      sc.left,
      sc.right,
      1,
      c,
      yaw,
      pitch,
      depth: _recess,
    );
    _capFace(
      canvas,
      sc.bottom,
      sc.left,
      sc.right,
      -1,
      c,
      yaw,
      pitch,
      depth: _recess,
    );
    _sideFace(
      canvas,
      sc.left,
      sc.top,
      sc.bottom,
      1,
      c,
      yaw,
      pitch,
      depth: _recess,
    );
    _sideFace(
      canvas,
      sc.right,
      sc.top,
      sc.bottom,
      -1,
      c,
      yaw,
      pitch,
      depth: _recess,
    );
  }

  /// A hop that settles: [height] at the top, [repeats] times.
  static double _bounce(
    double since,
    double height, {
    double period = 0.42,
    int repeats = 1,
  }) {
    if (since < 0 || since > period * repeats) return 0;
    final k = (since % period) / period;
    final decay = 1 - (since / (period * repeats)) * 0.5;
    return math.sin(math.pi * k) * height * decay;
  }

  /// 1 at the start, easing to 0 by [over] seconds.
  static double _fade(double since, double over) =>
      (1 - (since / over)).clamp(0.0, 1.0);

  @override
  bool shouldRepaint(_AvatarPainter old) => true;
}

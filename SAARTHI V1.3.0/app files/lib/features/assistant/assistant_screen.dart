import '../../core/services/telemetry.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/api/dto/chat_dto.dart';
import '../../core/services/speech_service.dart';
import '../../shared/widgets/pattern_background.dart';
import '../../shared/widgets/glass_panel.dart';
import '../avatar/saarthi_avatar.dart';
import '../../shared/widgets/instant_page_route.dart';
import 'assistant_chat.dart';

/// How far the starter card and the message box sit from the screen's sides:
/// the same, so the two line up.
const _sideInset = 24.0;

/// Talking to Enzo, Saarthi's assistant: type or speak, and it answers. Commands ("add gym
/// tomorrow at 6") are read back for a yes/no before anything changes;
/// follow-up questions ("why are you moving it?") arrive as a small card in
/// the conversation.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({
    super.key,
    this.name,
    this.listen = false,
    this.focus = false,
  });

  /// The user's first name, for the greeting.
  final String? name;

  /// Start listening as soon as the chat is open: the widget's mic.
  final bool listen;

  /// Put the keyboard up as soon as the chat is open: the widget's pill.
  final bool focus;

  static Future<void> open(
    BuildContext context, {
    String? name,
    bool listen = false,
    bool focus = false,
  }) => Navigator.of(
    context,
  ).push(route(name: name, listen: listen, focus: focus));

  /// The chat as a page. [instant] skips the slide in (when the app opens
  /// straight onto the chat from the home-screen widget); going back still
  /// slides, and the iOS back-swipe still works.
  static Route<void> route({
    String? name,
    bool listen = false,
    bool focus = false,
    bool instant = false,
  }) {
    Widget build(BuildContext _) =>
        AssistantScreen(name: name, listen: listen, focus: focus);
    return instant
        ? InstantPageRoute<void>(builder: build)
        : MaterialPageRoute<void>(builder: build);
  }

  /// When the chat is already the screen in front: start listening (or put
  /// the keyboard up) there, and return true. A second widget tap then
  /// doesn't open a second chat.
  static bool wakeIfInFront({required bool listen}) {
    final state = _AssistantScreenState._current;
    if (state == null || !state.mounted) return false;
    if (ModalRoute.of(state.context)?.isCurrent != true) return false;
    state._wake(listen: listen);
    return true;
  }

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  /// The chat on screen, if any (there is only ever one).
  static _AssistantScreenState? _current;

  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _avatar = AvatarController();
  final _focus = FocusNode();
  late final SpeechService _speech = context.read<SpeechService>();
  bool _listening = false;

  /// Things to try, each teaching one kind of request.
  static const _starters = [
    (Icons.today_outlined, "What's on today?"),
    (Icons.add_task, 'Add gym tomorrow at 6 pm'),
    (Icons.swap_horiz, 'Move my report to Friday'),
    (Icons.auto_awesome_outlined, 'What can you do?'),
  ];

  @override
  void initState() {
    super.initState();
    _speech; // capture now: looking it up while closing is unsafe
    _input.addListener(() {
      setState(() {}); // mic ↔ send
      _updateGaze();
    });
    _focus.addListener(_updateGaze);
    _current = this;
    // Enzo's screen switches on as the chat opens.
    // Then a cheerful "^ ^" hello once the picture is up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _avatar.powerOn();
      // Opened from the home-screen widget: go straight to what was tapped,
      // once the page has finished arriving (a keyboard rising mid-slide
      // looks broken).
      if (widget.listen || widget.focus) {
        _whenArrived(() => _wake(listen: widget.listen));
        if (widget.listen) return; // listening replaces the hello
      }
      Future<void>.delayed(const Duration(milliseconds: 550), () {
        if (mounted && _avatar.mood == AvatarMood.idle) {
          _avatar.react(
            AvatarMood.cheerful,
            hold: const Duration(milliseconds: 1400),
          );
        }
      });
    });
  }

  /// Runs [action] once this page's entrance animation has finished, or
  /// straight away if there is none.
  void _whenArrived(VoidCallback action) {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.status == AnimationStatus.completed) {
      action();
      return;
    }
    void arrived(AnimationStatus status) {
      if (status != AnimationStatus.completed) return;
      animation.removeStatusListener(arrived);
      if (mounted) action();
    }

    animation.addStatusListener(arrived);
  }

  /// The widget's mic: listen (unless already). Its pill: keyboard up.
  void _wake({required bool listen}) {
    if (listen) {
      _focus.unfocus();
      if (!_listening) _toggleMic();
    } else if (!_listening) {
      _focus.requestFocus();
    }
  }

  /// Enzo looks down at the input while you type into it; otherwise wherever
  /// its mood or curiosity takes it.
  void _updateGaze() {
    final typing = _focus.hasFocus || _input.text.isNotEmpty;
    const watching = {AvatarMood.idle, AvatarMood.sleepy, AvatarMood.curious};
    if (watching.contains(_avatar.mood)) {
      _avatar.gaze = typing ? const Offset(0, 0.9) : null;
    }
  }

  @override
  void dispose() {
    if (_current == this) _current = null;
    _speech.stopSpeaking();
    _focus.dispose();
    _input.dispose();
    _scroll.dispose();
    _avatar.dispose();
    super.dispose();
  }

  AssistantChat get _chat => context.read<AssistantChat>();

  Future<void> _send([String? text]) async {
    final t = (text ?? _input.text).trim();
    if (t.isEmpty) return;
    _input.clear();
    await _after(_chat.send(t));
  }

  Future<void> _answer(ChatOption o) {
    // A nod for yes, a shake for no, the moment it's tapped.
    if (o.value == 'yes') _avatar.nod();
    if (o.value == 'no') _avatar.shake();
    return _after(_chat.answer(o.value, display: o.label));
  }

  /// Thinking while the server works, then react to how it went and say the
  /// reply aloud with a moving mouth.
  Future<void> _after(Future<ChatOutcome> call) async {
    // Thinking looks up and aside on its own; drop the "watching you type".
    _avatar.gaze = null;
    _avatar.mood = AvatarMood.thinking;
    final outcome = await call;
    // Only how it went (a chat, a command, a failure), never the words.
    Telemetry.event('chat_message', {'outcome': outcome.name});
    if (!mounted) return;
    if (outcome == ChatOutcome.failed) _avatar.glitch();
    // Everything Enzo said since the user's last line: a reply can come with
    // a question of its own ("Added Gym to plan." + "Anything else?").
    final said = _chat.messages.reversed
        .takeWhile((m) => !m.fromUser)
        .toList()
        .reversed
        .map((m) => m.text)
        .join(' ');
    if (said.isNotEmpty && _chat.speakReplies) {
      // Looks at you while it speaks.
      _avatar.gaze = Offset.zero;
      _avatar.mood = AvatarMood.talking;
      await _speech.speak(said);
      if (!mounted) return;
    }
    _avatar.gaze = null;
    switch (outcome) {
      case ChatOutcome.applied:
        HapticFeedback.mediumImpact();
        _avatar.mood = AvatarMood.idle;
        _avatar.showEmote(
          AvatarEmote.check,
          hold: const Duration(milliseconds: 1100),
        );
        await Future<void>.delayed(const Duration(milliseconds: 1000));
        if (!mounted) return;
        await _avatar.react(
          AvatarMood.celebrate,
          hold: const Duration(milliseconds: 1600),
        );
      case ChatOutcome.failed:
        _avatar.mood = AvatarMood.idle;
        await _avatar.react(AvatarMood.concerned);
      case ChatOutcome.askedToConfirm:
        // Waiting on you: a curious look.
        _avatar.mood = AvatarMood.curious;
      default:
        _avatar.mood = AvatarMood.idle;
    }
    if (mounted) _updateGaze();
  }

  Future<void> _toggleMic() async {
    if (_listening) {
      await _speech.stop();
      return;
    }
    await _speech.stopSpeaking();
    final problem = await _speech.prepare();
    if (!mounted) return;
    if (problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            problem == SpeechUnavailable.permissionDenied
                ? 'Microphone access is off. Allow it in Settings, or type instead.'
                : "Voice isn't available on this device. Type instead.",
          ),
        ),
      );
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _listening = true);
    _avatar.mood = AvatarMood.listening;
    Telemetry.event('voice_input', {'where': 'chat'});
    var finalText = '';
    await _speech.listen(
      onResult: (text, isFinal) {
        _input.text = text;
        if (isFinal) finalText = text;
      },
      onError: (message) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      },
      onDone: () {
        if (!mounted) return;
        setState(() => _listening = false);
        _avatar.mood = AvatarMood.idle;
        final heard = finalText.isNotEmpty ? finalText : _input.text;
        if (heard.trim().isNotEmpty) _send(heard);
      },
    );
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chat = context.watch<AssistantChat>();
    final messages = chat.messages;
    final pending = chat.pending;
    // Show "typing" while the server works on something the user just said.
    final typing = chat.busy && (messages.lastOrNull?.fromUser ?? false);
    _scrollToEnd();

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        title: messages.isEmpty
            ? null
            : Row(
                children: [
                  SaarthiAvatar(
                    size: 46,
                    controller: _avatar,
                    semanticLabel: '',
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Enzo',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      _StatusLine(avatar: _avatar),
                    ],
                  ),
                ],
              ),
        actions: [
          IconButton(
            key: const ValueKey('speak-toggle'),
            tooltip: chat.speakReplies
                ? 'Mute spoken replies'
                : 'Speak replies aloud',
            icon: Icon(
              chat.speakReplies
                  ? Icons.volume_up_rounded
                  : Icons.volume_off_rounded,
            ),
            onPressed: () {
              setState(() => chat.speakReplies = !chat.speakReplies);
              if (!chat.speakReplies) _speech.stopSpeaking();
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Stack(
        children: [
          const Positioned.fill(child: PatternBackground()),
          SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: messages.isEmpty
                      ? _Welcome(
                          avatar: _avatar,
                          name: widget.name,
                          starters: _starters,
                          onTap: _send,
                        )
                      : ListView(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                          children: [
                            for (final (i, m) in messages.indexed)
                              _Bubble(
                                message: m,
                                // A run of Saarthi's lines shares one avatar,
                                // on its last line, like a messaging app.
                                showAvatar:
                                    !m.fromUser &&
                                    (i == messages.length - 1 ||
                                        messages[i + 1].fromUser) &&
                                    !(typing && i == messages.length - 1),
                                // Tighter spacing inside a run.
                                runStart:
                                    i == 0 ||
                                    messages[i - 1].fromUser != m.fromUser,
                              ),
                            if (typing) const _TypingBubble(),
                            if (pending != null &&
                                pending.options.isNotEmpty &&
                                !chat.busy)
                              _QuestionCard(
                                question: pending,
                                onAnswer: _answer,
                              ),
                          ],
                        ),
                ),
                _Composer(
                  controller: _input,
                  listening: _listening,
                  busy: chat.busy,
                  hint: _listening
                      ? 'Listening…'
                      : pending != null && pending.freeText
                      ? 'Tell me why…'
                      : 'Ask Enzo anything',
                  onSend: _send,
                  onMic: _toggleMic,
                  focusNode: _focus,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Here to help" / "Listening…" / "Thinking…" under the name.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.avatar});
  final AvatarController avatar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: avatar,
      builder: (_, _) {
        final (text, live) = switch (avatar.mood) {
          AvatarMood.listening => ('Listening…', true),
          AvatarMood.thinking => ('Thinking…', true),
          AvatarMood.talking => ('Speaking…', true),
          _ => ('Here to help', false),
        };
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: Text(
            text,
            key: ValueKey(text),
            style: theme.textTheme.labelSmall?.copyWith(
              color: live
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurface.withValues(alpha: 0.6),
              fontWeight: live ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        );
      },
    );
  }
}

/// Before the first message: Saarthi says hello and shows what to try.
class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.avatar,
    required this.name,
    required this.starters,
    required this.onTap,
  });

  final AvatarController avatar;
  final String? name;
  final List<(IconData, String)> starters;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final raw = name?.trim().split(' ').first ?? '';
    // Names are often typed in lowercase; greet with a capital.
    final first = raw.isEmpty ? null : raw[0].toUpperCase() + raw.substring(1);
    return ListView(
      padding: const EdgeInsets.fromLTRB(_sideInset, 12, _sideInset, 16),
      children: [
        // Tap Enzo for a wink, a giggle, a blush…
        Center(
          child: GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              avatar.poke();
            },
            child: SaarthiAvatar(size: 168, controller: avatar),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          first == null || first.isEmpty
              ? "Hi, I'm Enzo!"
              : "Hi $first, I'm Enzo!",
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Tell me what you need the way you’d tell a friend. I can add, '
          'move and plan your tasks, or just talk it through.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
            height: 1.4,
          ),
        ),
        const SizedBox(height: 22),
        GlassPanel(
          padding: const EdgeInsets.symmetric(vertical: 4),
          // Its own Material, so the rows' tap ripple shows on the glass.
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                for (final (i, (icon, text)) in starters.indexed) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 52,
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.08,
                      ),
                    ),
                  ListTile(
                    leading: Icon(icon, color: theme.colorScheme.primary),
                    title: Text(text, style: theme.textTheme.bodyLarge),
                    trailing: Icon(
                      Icons.arrow_outward_rounded,
                      size: 18,
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.35,
                      ),
                    ),
                    onTap: () => onTap(text),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Bubble corners: round everywhere except the one pointing at its sender.
BorderRadius _bubbleRadius({required bool fromUser}) => BorderRadius.only(
  topLeft: const Radius.circular(20),
  topRight: const Radius.circular(20),
  bottomLeft: Radius.circular(fromUser ? 20 : 6),
  bottomRight: Radius.circular(fromUser ? 6 : 20),
);

/// The column Enzo's small face sits in: the face plus breathing room
/// before the bubble (and its tail).
const double _replyFaceSize = 36;
const double _avatarSlot = _replyFaceSize + 14;

/// A speech-bubble outline: the rounded bubble, plus (for Enzo's line next to
/// its face) a little tail from the bottom-left corner pointing down at the
/// face, like a comic's dialogue box.
class _SpeechBubbleBorder extends ShapeBorder {
  const _SpeechBubbleBorder({required this.fromUser, required this.tail});

  final bool fromUser;
  final bool tail;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    var radius = _bubbleRadius(fromUser: fromUser);
    // With a tail, the bottom-left corner is square so the tail flows straight
    // out of the bubble's left edge.
    if (tail) radius = radius.copyWith(bottomLeft: Radius.zero);
    final body = Path()..addRRect(radius.toRRect(rect));
    if (!tail) return body;
    final l = rect.left, b = rect.bottom;
    // From the bottom edge, out to a tip below and left of the corner, and
    // back up the left side: curved sides, so it reads drawn, not cut.
    // Grows out of the very corner: the outer side continues the bubble's
    // left edge straight down, then curls out to a sharp tip aimed at the
    // face; the inner side sweeps back to the bottom edge in a deep arc.
    final pointer = Path()
      ..moveTo(l, b - 20)
      ..lineTo(l, b - 4)
      // Outer side: bulges out, then hooks left into the tip.
      ..cubicTo(l + 1, b + 9, l - 3, b + 15, l - 13, b + 15)
      // Inner side: a full curve back up to the bottom edge.
      ..cubicTo(l - 1, b + 14, l + 11, b + 8, l + 22, b)
      ..lineTo(l + 22, b - 20)
      ..close();
    return Path.combine(PathOperation.union, body, pointer);
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}

/// Bubble fill + soft shadow, with a tail when it is Enzo speaking beside
/// its face.
ShapeDecoration _bubbleDecoration({
  required Color color,
  required bool fromUser,
  required bool tail,
}) => ShapeDecoration(
  color: color,
  shape: _SpeechBubbleBorder(fromUser: fromUser, tail: tail),
  shadows: [
    BoxShadow(
      color: Colors.black.withValues(alpha: fromUser ? 0.10 : 0.06),
      blurRadius: 10,
      offset: const Offset(0, 3),
    ),
  ],
);

/// The small, still face beside Enzo's lines, a little below the bubble so
/// the tail points at it.
class _ReplyFace extends StatelessWidget {
  const _ReplyFace({this.mood = AvatarMood.idle});
  final AvatarMood mood;

  @override
  Widget build(BuildContext context) => Transform.translate(
    offset: const Offset(0, 20),
    // Its own size, at the left of the slot: a tight slot width would
    // otherwise stretch the face to fill it, eating the gap.
    child: Align(
      alignment: Alignment.bottomLeft,
      child: SaarthiAvatar(
        size: _replyFaceSize,
        mood: mood,
        animate: false,
        semanticLabel: '',
      ),
    ),
  );
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    required this.showAvatar,
    required this.runStart,
  });

  final ChatMessage message;
  final bool showAvatar;
  final bool runStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = message.fromUser;
    final failed = message.failed;
    final bg = user
        ? theme.colorScheme.primary
        : failed
        ? theme.colorScheme.errorContainer
        : theme.colorScheme.surface.withValues(alpha: 0.92);
    final fg = user
        ? theme.colorScheme.onPrimary
        : failed
        ? theme.colorScheme.onErrorContainer
        : theme.colorScheme.onSurface;

    final bubble = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: _bubbleDecoration(
        color: bg,
        fromUser: user,
        tail: !user && showAvatar,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (failed) ...[
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 6),
              child: Icon(Icons.error_outline_rounded, size: 16, color: fg),
            ),
          ],
          Flexible(
            child: Text(
              message.text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: fg,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );

    return Padding(
      // Room below for the face, which hangs a little under the bubble.
      padding: EdgeInsets.only(
        top: runStart ? 10 : 3,
        bottom: showAvatar ? 18 : 0,
      ),
      child: Row(
        mainAxisAlignment: user
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!user)
            SizedBox(
              width: _avatarSlot,
              child: showAvatar ? const _ReplyFace() : null,
            ),
          // Bubbles stop at about four-fifths of the width, like most chats.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.76,
            ),
            child: bubble,
          ),
        ],
      ),
    );
  }
}

/// Three dots that pulse in turn while Saarthi works out a reply.
class _TypingBubble extends StatefulWidget {
  const _TypingBubble();

  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('typing'),
      padding: const EdgeInsets.only(top: 10, bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          const SizedBox(
            width: _avatarSlot,
            child: _ReplyFace(mood: AvatarMood.thinking),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: _bubbleDecoration(
              color: theme.colorScheme.surface.withValues(alpha: 0.92),
              fromUser: false,
              tail: true,
            ),
            child: Semantics(
              label: 'Enzo is typing',
              child: AnimatedBuilder(
                animation: _c,
                builder: (_, _) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      if (i > 0) const SizedBox(width: 5),
                      Opacity(
                        opacity: _dot(i),
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.onSurface,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  double _dot(int i) {
    final p = (_c.value - i * 0.18) % 1.0;
    return 0.25 + 0.6 * Curves.easeOut.transform((1 - (p * 2 - 1).abs()));
  }
}

/// What Saarthi is waiting on, right under its question: the answers as
/// buttons, the first one primary.
class _QuestionCard extends StatelessWidget {
  const _QuestionCard({required this.question, required this.onAnswer});

  final ChatQuestion question;
  final ValueChanged<ChatOption> onAnswer;

  @override
  Widget build(BuildContext context) {
    final options = question.options;
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: _avatarSlot),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (i, o) in options.indexed)
            i == 0
                ? FilledButton(
                    key: ValueKey('answer-${o.value}'),
                    onPressed: () => onAnswer(o),
                    child: Text(_label(o)),
                  )
                : OutlinedButton(
                    key: ValueKey('answer-${o.value}'),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Theme.of(
                        context,
                      ).colorScheme.surface.withValues(alpha: 0.7),
                    ),
                    onPressed: () => onAnswer(o),
                    child: Text(_label(o)),
                  ),
        ],
      ),
    );
  }

  /// A bare yes/no reads better as what it does.
  String _label(ChatOption o) => question.kind == 'confirm'
      ? switch (o.value) {
          'yes' => 'Yes, do it',
          'no' => 'No',
          _ => o.label,
        }
      : o.label;
}

/// One pill: the text field, and a button that is the mic while the field is
/// empty and Send once there is something to send. Red with a stop square
/// while listening.
class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.listening,
    required this.busy,
    required this.hint,
    required this.onSend,
    required this.onMic,
    required this.focusNode,
  });

  final TextEditingController controller;
  final bool listening;
  final bool busy;
  final String hint;
  final Future<void> Function([String?]) onSend;
  final VoidCallback onMic;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasText = controller.text.trim().isNotEmpty;
    final showSend = hasText && !listening;

    final Widget action = showSend
        ? IconButton.filled(
            key: const ValueKey('chat-send'),
            tooltip: 'Send',
            style: IconButton.styleFrom(
              minimumSize: const Size(36, 36),
              fixedSize: const Size(36, 36),
              // The default 48-point touch area would hold the pill tall.
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: EdgeInsets.zero,
              iconSize: 20,
              // The app's iconButtonTheme paints every icon in the primary
              // colour, which on this primary fill hid the arrow (1 Dec).
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: theme.colorScheme.onPrimary,
            ),
            onPressed: busy ? null : () => onSend(),
            icon: const Icon(Icons.arrow_upward_rounded),
          )
        : IconButton.filled(
            key: const ValueKey('chat-mic'),
            tooltip: listening ? 'Stop listening' : 'Speak',
            style: IconButton.styleFrom(
              minimumSize: const Size(36, 36),
              fixedSize: const Size(36, 36),
              // The default 48-point touch area would hold the pill tall.
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: EdgeInsets.zero,
              iconSize: 20,
              backgroundColor: listening
                  ? theme.colorScheme.error
                  : theme.colorScheme.primary.withValues(alpha: 0.12),
              foregroundColor: listening
                  ? theme.colorScheme.onError
                  : theme.colorScheme.primary,
            ),
            onPressed: busy ? null : onMic,
            icon: Icon(listening ? Icons.stop_rounded : Icons.mic_rounded),
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(_sideInset, 6, _sideInset, 10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface.withValues(alpha: 0.95),
          // A true stadium: each end a half circle, whatever the height, so
          // its outermost point just touches the starter card's edge line
          // (a fixed 24 left a short straight piece on each end).
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: listening
                ? theme.colorScheme.error.withValues(alpha: 0.5)
                : theme.colorScheme.onSurface.withValues(alpha: 0.08),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('chat-input'),
                controller: controller,
                focusNode: focusNode,
                enabled: !busy,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                textCapitalization: TextCapitalization.sentences,
                style: theme.textTheme.bodyMedium?.copyWith(fontSize: 15.5),
                onSubmitted: (_) => onSend(),
                decoration: InputDecoration(
                  hintText: hint,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  filled: false,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 7),
                ),
              ),
            ),
            const SizedBox(width: 6),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 160),
              transitionBuilder: (child, a) =>
                  ScaleTransition(scale: a, child: child),
              child: action,
            ),
          ],
        ),
      ),
    );
  }
}

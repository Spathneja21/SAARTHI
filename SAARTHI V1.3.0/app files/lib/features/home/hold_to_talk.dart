import 'dart:async';

import 'package:flutter/services.dart';

import '../../core/api/dto/chat_dto.dart';
import '../../core/services/speech_service.dart';
import '../../core/services/telemetry.dart';
import '../assistant/assistant_chat.dart';
import '../avatar/saarthi_avatar.dart';
import 'widgets/enzo_speech.dart';

/// Hold Enzo to talk (Shabd, 4 Dec), like a walkie-talkie, without leaving
/// Home. While he's held he listens, and what he hears shows live in his
/// speech bubble. Letting go sends it through the same conversation as the
/// chat (`/voice/understand`), so it's understood the same way and shows up
/// there too. His answer comes in the bubble, spoken aloud when the chat's
/// speaker is on. A command's question ("Add Gym at 6?") gets its buttons in
/// the bubble, and nothing changes until one is pressed. Sliding the finger
/// off Enzo before letting go cancels.
///
/// The gestures come from Home's long-press: [start], [move], [end] and
/// [cancel].
class HoldToTalk {
  HoldToTalk({
    required this.speech,
    required this.chat,
    required this.says,
    required this.avatar,
    required this.openChat,
  });

  final SpeechService speech;
  final AssistantChat chat;
  final EnzoSays says;
  final AvatarController avatar;

  /// Opens the full chat: where to go when voice isn't available, or to
  /// answer a question by typing.
  final void Function() openChat;

  /// How far the finger has to slide off Enzo to cancel.
  static const cancelDistance = 72.0;

  /// How long to wait for the recogniser's last words after letting go.
  static const finishWait = Duration(seconds: 2);

  static const _listening = 'Listening…';

  bool _holding = false, _listeningNow = false, _cancelArmed = false;
  String _heard = '', _final = '';
  String? _error;
  Completer<void>? _done;

  /// Bumped by every press, so the steps of an earlier one give up.
  int _press = 0;

  /// Pressed and held: start listening.
  Future<void> start() async {
    final press = ++_press;
    _holding = true;
    _cancelArmed = false;
    _heard = _final = '';
    _error = null;
    if (chat.busy) {
      says.say('One moment, still on your last one.');
      return;
    }
    HapticFeedback.mediumImpact();
    await speech.stopSpeaking();
    final problem = await speech.prepare();
    if (press != _press) return;
    if (problem != null) {
      says.say(
        problem == SpeechUnavailable.permissionDenied
            ? 'Microphone access is off. Allow it in Settings, or type to me.'
            : "Voice isn't available here. Type to me instead.",
        actionLabel: 'Chat',
        onAction: openChat,
      );
      return;
    }
    // Let go while the microphone permission was being asked for: ready now,
    // but there's nothing to send yet.
    if (!_holding) {
      says.say('Ready. Hold me and talk.');
      return;
    }
    avatar
      ..mood = AvatarMood.listening
      ..gaze = const Offset(0.45, -0.8);
    says.hold(_listening);
    Telemetry.event('voice_input', {'where': 'hold'});
    final done = _done = Completer<void>();
    _listeningNow = true;
    await speech.listen(
      onResult: (text, isFinal) {
        if (press != _press) return;
        _heard = text;
        if (isFinal) _final = text;
        if (!_cancelArmed && _holding) says.hold(_quote(text));
      },
      onError: (message) {
        if (press == _press) _error = message;
      },
      onDone: () {
        if (press == _press) _listeningNow = false;
        if (!done.isCompleted) done.complete();
      },
    );
  }

  /// The finger moved, [fromStart] away from where it pressed. Far enough
  /// off Enzo, letting go cancels; back on, it sends again.
  void move(Offset fromStart) {
    if (!_holding || !says.held) return;
    final armed = fromStart.distance > cancelDistance;
    if (armed == _cancelArmed) return;
    _cancelArmed = armed;
    if (armed) HapticFeedback.selectionClick();
    says.hold(armed ? 'Let go to cancel' : _quote(_heard));
  }

  /// Let go: send what was heard, unless the finger slid off to cancel.
  Future<void> end() async {
    if (!_holding) return;
    _holding = false;
    if (_cancelArmed) return _abort();
    final press = _press;
    final done = _done;
    if (done == null) return; // never started listening
    if (_listeningNow) {
      await speech.stop();
      await done.future.timeout(finishWait, onTimeout: () {});
    }
    if (press != _press) return;
    final text = (_final.isNotEmpty ? _final : _heard).trim();
    if (text.isEmpty) {
      avatar
        ..mood = AvatarMood.idle
        ..gaze = null;
      says.say(_error ?? "I didn't catch that. Hold me and say it again.");
      return;
    }
    avatar
      ..mood = AvatarMood.thinking
      ..gaze = null;
    says.hold(_quote(text));
    await _report(await chat.send(text), press);
  }

  /// The long-press was interrupted. Also called for every plain tap (the
  /// long-press that never happened), so it only acts while Enzo is held:
  /// a tap must not wipe a question he's waiting on.
  Future<void> cancel() async {
    if (!_holding && !_listeningNow) return;
    await _abort();
  }

  /// Slid off, or interrupted: stop listening and say nothing.
  Future<void> _abort() async {
    _press++;
    _holding = false;
    _cancelArmed = false;
    _done = null;
    if (_listeningNow) {
      _listeningNow = false;
      await speech.cancel();
    }
    says.dismiss();
    avatar
      ..mood = AvatarMood.idle
      ..gaze = null;
  }

  /// One of a question's buttons, pressed in the bubble.
  Future<void> _answer(ChatOption option) async {
    final press = ++_press;
    avatar.mood = AvatarMood.thinking;
    says.hold(option.label);
    await _report(
      await chat.answer(option.value, display: option.label),
      press,
    );
  }

  /// Enzo's answer, in his bubble and out loud.
  Future<void> _report(ChatOutcome outcome, int press) async {
    if (press != _press) return;
    // Everything he said since the user's last line: a reply can come with
    // a question of its own ("Added Gym." + "Anything else?").
    final said = chat.messages.reversed
        .takeWhile((m) => !m.fromUser)
        .toList()
        .reversed
        .map((m) => m.text)
        .join(' ');
    final question = chat.pending;
    if (question != null) {
      final options = question.options.isEmpty
          ? ChatQuestion.yesNo
          : question.options;
      says.hold(
        said,
        actions: [
          if (question.freeText)
            EnzoAction('Type it', openChat, primary: true)
          else
            for (final (i, o) in options.indexed)
              EnzoAction(
                o.label,
                () => _answer(o),
                // The first option (Yes) is the one to press.
                primary: i == 0,
              ),
        ],
      );
    } else {
      says.say(
        said.isEmpty ? 'Done.' : said,
        actionLabel: outcome == ChatOutcome.failed ? 'Chat' : null,
        onAction: outcome == ChatOutcome.failed ? openChat : null,
      );
    }
    if (outcome == ChatOutcome.failed) avatar.glitch();
    if (said.isNotEmpty && chat.speakReplies) {
      avatar.mood = AvatarMood.talking;
      await speech.speak(said);
      if (press != _press) return;
    }
    switch (outcome) {
      case ChatOutcome.applied:
        HapticFeedback.mediumImpact();
        avatar
          ..mood = AvatarMood.idle
          ..showEmote(
            AvatarEmote.check,
            hold: const Duration(milliseconds: 1100),
          );
      case ChatOutcome.failed:
        avatar.mood = AvatarMood.idle;
        unawaited(avatar.react(AvatarMood.concerned));
      case ChatOutcome.askedToConfirm:
        // Waiting on the buttons: a curious look.
        avatar.mood = AvatarMood.curious;
      default:
        avatar.mood = AvatarMood.idle;
    }
  }

  static String _quote(String text) =>
      text.trim().isEmpty ? _listening : '“${text.trim()}”';
}

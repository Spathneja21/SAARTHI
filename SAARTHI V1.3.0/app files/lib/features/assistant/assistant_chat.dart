import 'package:flutter/foundation.dart';

import '../../core/api/api_client.dart';
import '../../core/api/dto/chat_dto.dart';
import '../../core/data/repositories/voice_repository.dart';

/// One line in the conversation.
@immutable
class ChatMessage {
  const ChatMessage({
    required this.fromUser,
    required this.text,
    this.failed = false,
  });

  final bool fromUser;
  final String text;

  /// Saarthi's line reports a failure (shown with a warning tint).
  final bool failed;
}

/// What the last exchange did, so the screen can react (avatar mood, refresh).
enum ChatOutcome { replied, askedToConfirm, applied, cancelled, failed }

/// The conversation with Saarthi, kept for the session so closing and
/// reopening the chat picks up where it left off.
///
/// Everything goes through the backend's chat routes: `/voice/understand`
/// reads a message (a command comes back as a yes/no question; anything else
/// is a Gemini reply), and `/voice/confirm` answers whatever Saarthi asked.
/// Nothing changes on the server until the user says yes.
class AssistantChat extends ChangeNotifier {
  AssistantChat(this._repo, {this.onApplied});

  final VoiceRepository _repo;

  /// Called after a confirmed command changed something, to refresh the app.
  Future<void> Function()? onApplied;

  /// Real turns sent along for context. The server reads the last 12; the
  /// English request below takes the other two.
  static const _historyTurns = 10;

  /// Enzo always answers in English. The server's chat prompt tells the model
  /// to match the user's style (Hinglish in, Hinglish out), so this standing
  /// request rides at the end of every history, where the model weighs it
  /// most. It is never shown in the chat.
  static const _englishOnly = [
    (
      fromUser: true,
      text:
          'Please always reply in English only, even when I write in Hindi '
          'or Hinglish.',
    ),
    (fromUser: false, text: 'Sure, I will always reply in English.'),
  ];

  final List<ChatMessage> _messages = [];
  List<ChatMessage> get messages => List.unmodifiable(_messages);

  ChatQuestion? _pending;

  /// The question Saarthi is waiting on, answered with its buttons (or by
  /// typing, when it takes free text).
  ChatQuestion? get pending => _pending;

  bool _busy = false;
  bool get busy => _busy;

  /// Reply out loud. On by default; the chat's speaker button toggles it.
  bool speakReplies = true;

  /// A typed or spoken message. When Saarthi is waiting for a free-text
  /// answer (why are you moving this?), the message is that answer.
  Future<ChatOutcome> send(String text) async {
    final t = text.trim();
    if (t.isEmpty || _busy) return ChatOutcome.replied;
    final q = _pending;
    if (q != null && q.freeText) return answer(t, display: t);

    final history = [
      for (final m in _messages.reversed.take(_historyTurns).toList().reversed)
        (fromUser: m.fromUser, text: m.text),
      ..._englishOnly,
    ];
    _add(ChatMessage(fromUser: true, text: t));
    // A new message replaces a question left unanswered.
    _pending = null;
    return _run(() async {
      final u = await _repo.understand(t, history: history);
      _say(u.reply, u.confirm);
      _pending = u.confirm;
      return u.confirm != null
          ? ChatOutcome.askedToConfirm
          : ChatOutcome.replied;
    });
  }

  /// Answers the pending question with [value] ("yes", "no", or free text).
  /// [display] is what the user's bubble shows (the button's label).
  Future<ChatOutcome> answer(String value, {String? display}) async {
    final q = _pending;
    if (q == null || _busy) return ChatOutcome.replied;
    _add(ChatMessage(fromUser: true, text: display ?? value));
    _pending = null;
    return _run(() async {
      try {
        final a = await _repo.confirm(q.token, value);
        _say(a.reply, a.next, failed: a.status == 'failed');
        _pending = a.next;
        if (a.applied) {
          await onApplied?.call();
          return ChatOutcome.applied;
        }
        return switch (a.status) {
          'cancelled' => ChatOutcome.cancelled,
          'failed' => ChatOutcome.failed,
          _ =>
            a.next != null ? ChatOutcome.askedToConfirm : ChatOutcome.replied,
        };
      } on ApiException catch (e) {
        if (e.statusCode == 422) _pending = q; // still open: answer it properly
        _add(
          ChatMessage(
            fromUser: false,
            failed: true,
            text: e.statusCode == 410
                ? 'That question timed out. Say it again and I\'ll ask once more.'
                : e.message,
          ),
        );
        return ChatOutcome.failed;
      }
    });
  }

  Future<ChatOutcome> _run(Future<ChatOutcome> Function() body) async {
    _busy = true;
    notifyListeners();
    try {
      return await body();
    } on ApiUnreachableException {
      _add(
        const ChatMessage(
          fromUser: false,
          failed: true,
          text:
              "I can't reach the server right now. Check your connection and try again.",
        ),
      );
      return ChatOutcome.failed;
    } on ApiException catch (e) {
      _add(ChatMessage(fromUser: false, failed: true, text: e.message));
      return ChatOutcome.failed;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Saarthi's reply, then its question as a line of its own when the reply
  /// doesn't already ask it. After an add, the server replies "Added Gym to
  /// plan." and puts "Is there anything else I can handle for you?" only in
  /// the question; showing just its buttons made "No, plan my tasks" look like
  /// it came out of nowhere.
  void _say(String reply, ChatQuestion? question, {bool failed = false}) {
    _add(ChatMessage(fromUser: false, text: reply, failed: failed));
    final ask = question?.text.trim() ?? '';
    if (ask.isNotEmpty && !reply.contains(ask)) {
      _add(ChatMessage(fromUser: false, text: ask));
    }
  }

  void _add(ChatMessage m) {
    _messages.add(m);
    notifyListeners();
  }

  /// Sign-out: the next person must not see this conversation.
  void clear() {
    _messages.clear();
    _pending = null;
    _busy = false;
    notifyListeners();
  }
}

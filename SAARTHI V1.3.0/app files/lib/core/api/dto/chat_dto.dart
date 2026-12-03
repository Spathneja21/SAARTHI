import 'package:flutter/foundation.dart';

/// One answer the chat offers as a button, e.g. "No, plan my tasks" → "no".
@immutable
class ChatOption {
  const ChatOption(this.label, this.value);
  final String label;
  final String value;
}

/// A question the server is waiting on (`/voice/confirm` answers it).
///
/// Kinds, from services/voice_service.py: `confirm` (do the command? yes/no),
/// `reason` (why move it? free text), `mistaken` (added by mistake? yes/no),
/// `plan` ("anything else I can handle?").
@immutable
class ChatQuestion {
  const ChatQuestion({
    required this.token,
    required this.kind,
    required this.text,
    this.freeText = false,
    this.options = const [],
  });

  final String token;
  final String kind;
  final String text;

  /// Answered by typing (a reason), not only by the buttons.
  final bool freeText;
  final List<ChatOption> options;

  static const yesNo = [ChatOption('Yes', 'yes'), ChatOption('No', 'no')];

  factory ChatQuestion.fromJson(Map<String, dynamic> json) => ChatQuestion(
    token: json['token'] as String,
    kind: json['kind'] as String? ?? 'confirm',
    text: json['text'] as String? ?? '',
    freeText: json['free_text'] as bool? ?? false,
    options: [
      for (final o in (json['options'] as List<dynamic>? ?? const []))
        if (o is Map)
          ChatOption(o['label'].toString(), o['value'].toString()),
    ],
  );
}

/// `POST /voice/understand`: what Saarthi made of a message. Read-only: a
/// command is only carried out once the user confirms it.
@immutable
class ChatUnderstanding {
  const ChatUnderstanding({
    required this.reply,
    required this.intent,
    this.confirm,
    this.readBy,
  });

  final String reply;

  /// add_task, delete_task, complete_task, show_tasks, reschedule_task, or
  /// unknown (plain conversation).
  final String intent;

  /// Set when the message was a command: answer yes/no to carry it out.
  final ChatQuestion? confirm;

  /// `rules`, `llm`, or `chat · <model>`: useful when debugging.
  final String? readBy;

  bool get isCommand => intent != 'unknown';

  factory ChatUnderstanding.fromJson(Map<String, dynamic> json) {
    final token = json['token'] as String?;
    final reply = json['reply'] as String? ?? '';
    return ChatUnderstanding(
      reply: reply,
      intent: json['intent'] as String? ?? 'unknown',
      readBy: json['read_by'] as String?,
      confirm: json['needs_confirmation'] == true && token != null
          ? ChatQuestion(
              token: token,
              kind: 'confirm',
              text: reply,
              options: ChatQuestion.yesNo,
            )
          : null,
    );
  }
}

/// `POST /voice/confirm`: the outcome of answering a question.
@immutable
class ChatAnswer {
  const ChatAnswer({
    required this.status,
    required this.applied,
    required this.reply,
    this.next,
  });

  /// done, cancelled, failed, …
  final String status;

  /// Something changed on the server (a task added, moved, done, dropped).
  final bool applied;
  final String reply;

  /// The follow-up question, if any.
  final ChatQuestion? next;

  factory ChatAnswer.fromJson(Map<String, dynamic> json) {
    final q = json['question'];
    return ChatAnswer(
      status: json['status'] as String? ?? 'done',
      applied: json['applied'] as bool? ?? false,
      reply: json['reply'] as String? ?? '',
      next: q is Map<String, dynamic> ? ChatQuestion.fromJson(q) : null,
    );
  }
}

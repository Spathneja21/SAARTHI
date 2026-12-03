import '../../api/api_client.dart';
import '../../api/dto/chat_dto.dart';
import '../../api/dto/voice_dto.dart';

/// Turns a transcribed command into a structured one, over the AURA backend.
///
/// Read-only: `/voice/parse` never changes anything. Applying the command goes
/// through [TaskRepository] like any other edit, after the user confirms it.
class VoiceRepository {
  VoiceRepository(this._api);

  final ApiClient _api;

  Future<VoiceParseResult> parse(String text) async {
    final data =
        await _api.post('/voice/parse', body: {'text': text})
            as Map<String, dynamic>;
    return VoiceParseResult.fromJson(data);
  }

  /// The chat: a message, with the recent turns for context. Commands come
  /// back with a yes/no question; anything else is a conversational reply.
  Future<ChatUnderstanding> understand(
    String text, {
    List<({bool fromUser, String text})> history = const [],
  }) async {
    final data =
        await _api.post(
              '/voice/understand',
              body: {
                'text': text,
                'history': [
                  for (final h in history)
                    {'role': h.fromUser ? 'user' : 'assistant', 'text': h.text},
                ],
              },
            )
            as Map<String, dynamic>;
    return ChatUnderstanding.fromJson(data);
  }

  /// Answers the chat's open question. Throws [ApiException] 410 when it has
  /// expired (15 minutes, or the server restarted), 422 for a non yes/no.
  Future<ChatAnswer> confirm(String token, String answer) async {
    final data =
        await _api.post(
              '/voice/confirm',
              body: {'token': token, 'answer': answer},
            )
            as Map<String, dynamic>;
    return ChatAnswer.fromJson(data);
  }
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/api/dto/voice_dto.dart';
import 'package:saarthi/core/data/repositories/voice_repository.dart';

/// Exercises the repository through a real [ApiClient] with only the network
/// replaced, so the auth header, body encoding and error mapping are the ones
/// the app will use.
VoiceRepository _repo(MockClientHandler handler) => VoiceRepository(
      ApiClient.withTokenProvider(
        () async => 'test-token',
        httpClient: MockClient(handler),
        baseUrl: 'http://aura.test',
      ),
    );

const _okBody = {
  'intent': 'complete_task',
  'raw_text': 'mark task 3 as done',
  'task_name': '3',
  'duration_minutes': null,
  'priority': null,
  'deadline': null,
  'spoken_at': null,
  'day': null,
  'heard': {'date': null, 'time': null, 'deadline': null, 'priority': null},
  'matches': [
    {'task_id': 't3', 'title': 'Task 3', 'score': 0.9},
  ],
  'reply': 'Mark Task 3 as done?',
};

void main() {
  test('posts the transcript with the caller\'s token', () async {
    late http.Request sent;
    final repo = _repo((request) async {
      sent = request;
      return http.Response(jsonEncode(_okBody), 200,
          headers: {'content-type': 'application/json'});
    });

    final result = await repo.parse('mark task 3 as done');

    expect(sent.method, 'POST');
    expect(sent.url.toString(), 'http://aura.test/voice/parse');
    expect(sent.headers['Authorization'], 'Bearer test-token');
    expect(jsonDecode(sent.body), {'text': 'mark task 3 as done'});
    expect(result.intent, VoiceIntent.completeTask);
    expect(result.matches.single.taskId, 't3');
  });

  test('a rejected transcript surfaces as a validation error', () async {
    final repo = _repo((_) async => http.Response(
          jsonEncode({
            'detail': [
              {'loc': ['body', 'text'], 'msg': 'String should have at least 1 character'},
            ],
          }),
          422,
        ));

    await expectLater(
      repo.parse(''),
      throwsA(isA<ApiException>()
          .having((e) => e.isValidationError, 'isValidationError', isTrue)),
    );
  });
}

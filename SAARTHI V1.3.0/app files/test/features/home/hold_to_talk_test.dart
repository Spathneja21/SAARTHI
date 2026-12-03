import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/api/dto/chat_dto.dart';
import 'package:saarthi/core/data/repositories/voice_repository.dart';
import 'package:saarthi/core/services/speech_service.dart';
import 'package:saarthi/features/assistant/assistant_chat.dart';
import 'package:saarthi/features/avatar/saarthi_avatar.dart';
import 'package:saarthi/features/home/hold_to_talk.dart';
import 'package:saarthi/features/home/widgets/enzo_speech.dart';

/// Scripted backend chat.
class _FakeVoice extends VoiceRepository {
  _FakeVoice() : super(ApiClient.withTokenProvider(() async => null));

  ChatUnderstanding Function(String text) onUnderstand = (t) =>
      ChatUnderstanding(reply: 'You said $t', intent: 'unknown');
  final sent = <String>[];
  final answers = <String>[];

  @override
  Future<ChatUnderstanding> understand(
    String text, {
    List<({bool fromUser, String text})> history = const [],
  }) async {
    sent.add(text);
    return onUnderstand(text);
  }

  @override
  Future<ChatAnswer> confirm(String token, String answer) async {
    answers.add(answer);
    return const ChatAnswer(status: 'done', applied: true, reply: 'Added Gym.');
  }
}

/// A recogniser the test speaks into: [say] delivers words, and stopping
/// finishes with what was last said.
class _ScriptedSpeech implements SpeechService {
  SpeechUnavailable? unavailable;
  void Function(String, bool)? _onResult;
  void Function()? _onDone;
  var cancelled = 0;
  final spoken = <String>[];

  void say(String text, {bool isFinal = false}) =>
      _onResult?.call(text, isFinal);

  @override
  Future<SpeechUnavailable?> prepare() async => unavailable;
  @override
  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String message) onError,
    required void Function() onDone,
  }) async {
    _onResult = onResult;
    _onDone = onDone;
  }

  @override
  Future<void> stop() async => _onDone?.call();
  @override
  Future<void> cancel() async {
    cancelled++;
    _onDone?.call();
  }

  @override
  Future<void> speak(String text) async => spoken.add(text);
  @override
  Future<void> stopSpeaking() async {}
  @override
  void dispose() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeVoice voice;
  late _ScriptedSpeech speech;
  late AssistantChat chat;
  late EnzoSays says;
  late HoldToTalk talk;
  var chatsOpened = 0;

  setUp(() {
    voice = _FakeVoice();
    speech = _ScriptedSpeech();
    chat = AssistantChat(voice);
    says = EnzoSays();
    chatsOpened = 0;
    talk = HoldToTalk(
      speech: speech,
      chat: chat,
      says: says,
      avatar: AvatarController(),
      openChat: () => chatsOpened++,
    );
  });

  tearDown(() => says.dispose());

  test('held, it listens and shows what it hears as it hears it', () async {
    await talk.start();
    expect(says.held, isTrue);
    expect(says.line!.text, 'Listening…');

    speech.say('add gym');
    expect(says.line!.text, '“add gym”');
    speech.say('add gym tomorrow at 7');
    expect(says.line!.text, '“add gym tomorrow at 7”');
  });

  test('let go, it sends what it heard and answers in the bubble', () async {
    await talk.start();
    speech.say('how is my day', isFinal: true);
    await talk.end();

    expect(voice.sent, ['how is my day']);
    expect(says.held, isFalse);
    expect(says.line!.text, 'You said how is my day');
    expect(speech.spoken, ['You said how is my day']);
  });

  test('a command asks first, and Yes in the bubble carries it out', () async {
    voice.onUnderstand = (_) => const ChatUnderstanding(
      reply: 'Add Gym tomorrow at 7 AM?',
      intent: 'add_task',
      confirm: ChatQuestion(
        token: 't1',
        kind: 'confirm',
        text: 'Add Gym tomorrow at 7 AM?',
        options: ChatQuestion.yesNo,
      ),
    );
    await talk.start();
    speech.say('add gym tomorrow at 7', isFinal: true);
    await talk.end();

    expect(says.held, isTrue, reason: 'waits for an answer');
    final actions = says.line!.actions;
    expect(actions.map((a) => a.label), ['Yes', 'No']);
    expect(voice.answers, isEmpty, reason: 'nothing changes before Yes');

    actions.first.onPressed();
    await pumpEventQueue();
    expect(voice.answers, ['yes']);
    expect(says.line!.text, 'Added Gym.');
  });

  test('sliding off before letting go cancels', () async {
    await talk.start();
    speech.say('delete everything');
    talk.move(const Offset(0, -120));
    expect(says.line!.text, 'Let go to cancel');
    await talk.end();

    expect(voice.sent, isEmpty);
    expect(speech.cancelled, 1);
    expect(says.line, isNull);
  });

  test('sliding back on sends after all', () async {
    await talk.start();
    speech.say('plan my day', isFinal: true);
    talk.move(const Offset(0, -120));
    talk.move(const Offset(0, -10));
    expect(says.line!.text, '“plan my day”');
    await talk.end();
    expect(voice.sent, ['plan my day']);
  });

  test('a plain tap leaves a waiting question alone', () async {
    says.hold('Add Gym?', actions: [EnzoAction('Yes', () {})]);
    await talk.cancel(); // what a tap's "long-press cancelled" calls
    expect(says.line!.text, 'Add Gym?');
  });

  test('nothing heard: it asks again, and sends nothing', () async {
    await talk.start();
    await talk.end();
    expect(voice.sent, isEmpty);
    expect(says.line!.text, contains("didn't catch that"));
  });

  test('without voice, it points to the chat', () async {
    speech.unavailable = SpeechUnavailable.permissionDenied;
    await talk.start();
    expect(says.line!.text, contains('Microphone access is off'));
    says.line!.onAction!();
    expect(chatsOpened, 1);
  });
}

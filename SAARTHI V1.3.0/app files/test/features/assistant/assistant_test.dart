import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/api/dto/chat_dto.dart';
import 'package:saarthi/core/data/repositories/voice_repository.dart';
import 'package:saarthi/core/services/speech_service.dart';
import 'package:saarthi/features/assistant/assistant_chat.dart';
import 'package:saarthi/features/assistant/assistant_screen.dart';
import 'package:saarthi/features/avatar/saarthi_avatar.dart';

/// Scripted backend chat: understand() and answer() return what the test set.
class _FakeVoice extends VoiceRepository {
  _FakeVoice() : super(ApiClient.withTokenProvider(() async => null));

  ChatUnderstanding Function(String text) onUnderstand = (t) =>
      ChatUnderstanding(reply: 'You said $t', intent: 'unknown');
  ChatAnswer Function(String token, String answer) onAnswer = (_, _) =>
      const ChatAnswer(status: 'done', applied: true, reply: 'Done.');
  final sentHistory = <List<({bool fromUser, String text})>>[];
  final answers = <(String, String)>[];

  @override
  Future<ChatUnderstanding> understand(
    String text, {
    List<({bool fromUser, String text})> history = const [],
  }) async {
    sentHistory.add(history);
    return onUnderstand(text);
  }

  @override
  Future<ChatAnswer> confirm(String token, String answer) async {
    answers.add((token, answer));
    return onAnswer(token, answer);
  }
}

class _QuietSpeech implements SpeechService {
  final spoken = <String>[];
  var listens = 0;
  @override
  Future<SpeechUnavailable?> prepare() async => null;
  @override
  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String message) onError,
    required void Function() onDone,
  }) async => listens++;
  @override
  Future<void> stop() async {}
  @override
  Future<void> cancel() async {}
  @override
  Future<void> speak(String text) async => spoken.add(text);
  @override
  Future<void> stopSpeaking() async {}
  @override
  void dispose() {}
}

ChatUnderstanding _command(String reply) => ChatUnderstanding(
  reply: reply,
  intent: 'add_task',
  confirm: ChatQuestion(
    token: 'tok1',
    kind: 'confirm',
    text: reply,
    options: ChatQuestion.yesNo,
  ),
);

void main() {
  group('conversation', () {
    test('a command asks first; yes carries it out and refreshes', () async {
      final voice = _FakeVoice()
        ..onUnderstand = (_) => _command('Add Gym at 6 PM?');
      var refreshed = 0;
      final chat = AssistantChat(voice, onApplied: () async => refreshed++);

      expect(await chat.send('add gym at 6'), ChatOutcome.askedToConfirm);
      expect(chat.pending!.options.map((o) => o.value), ['yes', 'no']);

      expect(await chat.answer('yes', display: 'Yes'), ChatOutcome.applied);
      expect(voice.answers.single, ('tok1', 'yes'));
      expect(refreshed, 1);
      expect(chat.pending, isNull);
      expect(chat.messages.map((m) => m.text), [
        'add gym at 6',
        'Add Gym at 6 PM?',
        'Yes',
        'Done.',
      ]);
    });

    test(
      'a follow-up question that takes free text is answered by typing',
      () async {
        final voice = _FakeVoice()
          ..onUnderstand = ((_) =>
              _command('Move Report and let the planner pick?'))
          ..onAnswer = (token, answer) => token == 'tok1'
              ? const ChatAnswer(
                  status: 'done',
                  applied: false,
                  reply: 'Why are you moving it?',
                  next: ChatQuestion(
                    token: 'tok2',
                    kind: 'reason',
                    text: 'Why?',
                    freeText: true,
                  ),
                )
              : const ChatAnswer(
                  status: 'done',
                  applied: true,
                  reply: 'Got it.',
                );
        final chat = AssistantChat(voice);
        await chat.send('move report');
        await chat.answer('yes');
        expect(chat.pending!.freeText, isTrue);

        // The next message is the answer, not a new command.
        expect(await chat.send('a meeting came up'), ChatOutcome.applied);
        expect(voice.answers.last, ('tok2', 'a meeting came up'));
        expect(
          voice.sentHistory,
          hasLength(1),
          reason: 'not sent to understand',
        );
      },
    );

    test('a question that is not in the reply gets its own line', () async {
      // The real add → plan exchange: the reply says what happened, the
      // question rides separately with its two buttons.
      final voice = _FakeVoice()
        ..onUnderstand = ((_) => _command('Add Study sesh, due Tue 2 PM?'))
        ..onAnswer = (token, _) => token == 'tok1'
            ? const ChatAnswer(
                status: 'done',
                applied: true,
                reply: 'Added Study sesh to plan.',
                next: ChatQuestion(
                  token: 'tok2',
                  kind: 'plan',
                  text: 'Is there anything else I can handle for you?',
                  options: [
                    ChatOption('No, plan my tasks', 'no'),
                    ChatOption('Yes, something else', 'yes'),
                  ],
                ),
              )
            : const ChatAnswer(
                status: 'done',
                applied: true,
                reply: 'Planned.',
              );
      final chat = AssistantChat(voice);
      await chat.send('add study sesh');
      await chat.answer('yes', display: 'Yes, do it');
      await chat.answer('no', display: 'No, plan my tasks');
      expect(chat.messages.map((m) => m.text), [
        'add study sesh',
        'Add Study sesh, due Tue 2 PM?', // the question is the reply: once
        'Yes, do it',
        'Added Study sesh to plan.',
        'Is there anything else I can handle for you?',
        'No, plan my tasks',
        'Planned.',
      ]);
    });

    test('an expired question says so and lets the user start again', () async {
      final voice = _FakeVoice()
        ..onUnderstand = ((_) => _command('Add Gym?'))
        ..onAnswer = ((_, _) => throw ApiException(410, 'expired'));
      final chat = AssistantChat(voice);
      await chat.send('add gym');
      expect(await chat.answer('yes'), ChatOutcome.failed);
      expect(chat.messages.last.failed, isTrue);
      expect(chat.messages.last.text, contains('timed out'));
      expect(chat.pending, isNull);
    });

    test('recent turns go along as context', () async {
      final voice = _FakeVoice();
      final chat = AssistantChat(voice);
      await chat.send('hello');
      await chat.send('and again');
      final sent = voice.sentHistory.last;
      expect(sent.take(2).map((h) => h.text), ['hello', 'You said hello']);
      expect(sent.first.fromUser, isTrue);
    });

    test(
      'every message asks for English replies, last, without showing it',
      () async {
        final voice = _FakeVoice();
        final chat = AssistantChat(voice);
        for (var i = 0; i < 9; i++) {
          await chat.send('message $i');
        }
        final sent = voice.sentHistory.last;
        // The server keeps only the last 12 turns: the request must be in them.
        expect(sent, hasLength(12));
        expect(sent[10].fromUser, isTrue);
        expect(sent[10].text, contains('English'));
        expect(sent[11].fromUser, isFalse);
        expect(
          chat.messages.map((m) => m.text).join(),
          isNot(contains('English')),
        );
      },
    );

    test('signing out forgets the conversation', () async {
      final chat = AssistantChat(_FakeVoice());
      await chat.send('hello');
      chat.clear();
      expect(chat.messages, isEmpty);
    });
  });

  test('react() shows a mood for a moment, then goes back', () async {
    final c = AvatarController();
    final done = c.react(
      AvatarMood.happy,
      hold: const Duration(milliseconds: 10),
    );
    expect(c.mood, AvatarMood.happy);
    await done;
    expect(c.mood, AvatarMood.idle);
  });

  testWidgets('the chat screen: a command, confirmed with a tap', (
    tester,
  ) async {
    // Reduce Motion: the avatar's clock stops, so pumpAndSettle can settle.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final voice = _FakeVoice()
      ..onUnderstand = (_) => _command('Add Gym at 6 PM?');
    final speech = _QuietSpeech();
    final chat = AssistantChat(voice);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: chat),
          Provider<SpeechService>.value(value: speech),
        ],
        child: const MaterialApp(home: AssistantScreen()),
      ),
    );
    expect(find.text("What's on today?"), findsOneWidget, reason: 'starters');

    // The mic button turns into Send once there is text.
    expect(find.byKey(const ValueKey('chat-mic')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('chat-input')),
      'add gym at 6',
    );
    await tester.pumpAndSettle(); // let the mic → send swap finish
    expect(find.byKey(const ValueKey('chat-mic')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('chat-send')));
    await tester.pumpAndSettle();
    expect(find.text('Add Gym at 6 PM?'), findsOneWidget);
    expect(speech.spoken, ['Add Gym at 6 PM?']);

    await tester.tap(find.byKey(const ValueKey('answer-yes')));
    await tester.pump();
    // The ✓ emote (1 s), then the celebration (1.6 s).
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Done.'), findsOneWidget);
    expect(find.byKey(const ValueKey('answer-yes')), findsNothing);
  });

  group('opened from the home-screen widget', () {
    Future<_QuietSpeech> open(
      WidgetTester tester, {
      bool listen = false,
      bool focus = false,
    }) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final speech = _QuietSpeech();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: AssistantChat(_FakeVoice())),
            Provider<SpeechService>.value(value: speech),
          ],
          child: MaterialApp(
            home: AssistantScreen(listen: listen, focus: focus),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      return speech;
    }

    testWidgets('the mic starts listening straight away', (tester) async {
      final speech = await open(tester, listen: true);
      expect(speech.listens, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });

    // Normal motion: with Reduce Motion on there is no slide to wait for.
    testWidgets('the mic waits until the chat has slid in', (tester) async {
      final speech = _QuietSpeech();
      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: AssistantChat(_FakeVoice())),
            Provider<SpeechService>.value(value: speech),
          ],
          child: MaterialApp(
            navigatorKey: navigatorKey,
            home: const SizedBox(),
          ),
        ),
      );
      navigatorKey.currentState!.push(AssistantScreen.route(listen: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(speech.listens, 0, reason: 'still sliding in');
      await tester.pump(const Duration(milliseconds: 400));
      expect(speech.listens, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a chat already in front is woken, not opened again', (
      tester,
    ) async {
      final speech = await open(tester);
      expect(speech.listens, 0);
      expect(AssistantScreen.wakeIfInFront(listen: true), isTrue);
      await tester.pump();
      expect(speech.listens, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      expect(
        AssistantScreen.wakeIfInFront(listen: true),
        isFalse,
        reason: 'no chat on screen any more',
      );
    });

    testWidgets('the pill puts the keyboard up', (tester) async {
      final speech = await open(tester, focus: true);
      expect(speech.listens, 0);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('chat-input')),
      );
      expect(field.focusNode?.hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });
  });
}

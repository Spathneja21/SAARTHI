import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/api/dto/voice_dto.dart';
import 'package:saarthi/core/data/repositories/voice_repository.dart';
import 'package:saarthi/core/services/speech_service.dart';
import 'package:saarthi/features/voice/voice_sheet.dart';

/// Speech the test controls: [hear] plays the part of the user talking.
class _FakeSpeech implements SpeechService {
  _FakeSpeech({this.unavailable});

  final SpeechUnavailable? unavailable;
  final spoken = <String>[];
  void Function(String text, bool isFinal)? _onResult;

  void Function(String message)? _onError;
  void Function()? _onDone;
  int stops = 0;

  void hear(String text, {bool isFinal = false}) => _onResult!(text, isFinal);

  void fail(String message) => _onError!(message);

  /// The recogniser reports that listening is over, without a final result —
  /// what the real plugin does when the user stops before anything was
  /// recognised.
  void end() => _onDone!();

  @override
  Future<SpeechUnavailable?> prepare() async => unavailable;

  @override
  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String message) onError,
    required void Function() onDone,
  }) async {
    _onResult = onResult;
    _onError = onError;
    _onDone = onDone;
  }

  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> cancel() async {}

  @override
  Future<void> speak(String text) async => spoken.add(text);

  @override
  Future<void> stopSpeaking() async {}

  @override
  void dispose() {}
}

/// Answers `/voice/parse` from a script instead of the backend.
class _FakeVoice extends VoiceRepository {
  _FakeVoice(this.answer) : super(ApiClient.withTokenProvider(() async => null));

  final VoiceParseResult Function(String text) answer;
  final asked = <String>[];

  @override
  Future<VoiceParseResult> parse(String text) async {
    asked.add(text);
    return answer(text);
  }
}

VoiceParseResult _result(
  VoiceIntent intent, {
  String reply = '',
  List<VoiceTaskMatch> matches = const [],
}) =>
    VoiceParseResult(
      intent: intent,
      rawText: '',
      heard: const VoiceHeard(),
      matches: matches,
      reply: reply,
    );

/// Opens the sheet from a button, the way the home screen does, and returns a
/// getter for what it popped with.
Future<VoiceParseResult? Function()> _open(
  WidgetTester tester,
  SpeechService speech,
  VoiceRepository voice,
) async {
  VoiceParseResult? popped;
  // Reduce Motion on: the listening beam circles forever otherwise, and
  // pumpAndSettle would wait on it for good. LiveBeam honours the setting.
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<SpeechService>.value(value: speech),
        Provider<VoiceRepository>.value(value: voice),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => popped = await VoiceSheet.show(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return () => popped;
}

void main() {
  testWidgets('shows the transcript as it is heard, then sends the final one',
      (tester) async {
    final speech = _FakeSpeech();
    final voice = _FakeVoice((_) => _result(VoiceIntent.addTask));
    final popped = await _open(tester, speech, voice);

    expect(find.text('Listening…'), findsOneWidget);

    speech.hear('add gym');
    await tester.pump();
    expect(find.text('add gym'), findsOneWidget);
    expect(voice.asked, isEmpty, reason: 'partial results are not sent');

    speech.hear('add gym tomorrow at 7 PM', isFinal: true);
    await tester.pumpAndSettle();

    expect(voice.asked, ['add gym tomorrow at 7 PM']);
    expect(popped()?.intent, VoiceIntent.addTask);
    expect(find.byType(VoiceSheet), findsNothing);
  });

  testWidgets('an unknown command stays open, says why, and can be retyped',
      (tester) async {
    final speech = _FakeSpeech();
    final voice = _FakeVoice((text) => text.startsWith('add')
        ? _result(VoiceIntent.addTask)
        : _result(VoiceIntent.unknown, reply: "Sorry, I didn't quite catch that."));
    final popped = await _open(tester, speech, voice);

    speech.hear('the weather is nice', isFinal: true);
    await tester.pumpAndSettle();

    expect(find.byType(VoiceSheet), findsOneWidget);
    expect(find.text("Sorry, I didn't quite catch that."), findsOneWidget);
    expect(speech.spoken, ["Sorry, I didn't quite catch that."]);

    await tester.enterText(find.byType(TextField), 'add laundry');
    await tester.tap(find.widgetWithText(FilledButton, 'Send'));
    await tester.pumpAndSettle();

    expect(voice.asked.last, 'add laundry');
    expect(popped()?.intent, VoiceIntent.addTask);
  });

  testWidgets('a task name that matches nothing stays open', (tester) async {
    final speech = _FakeSpeech();
    final voice = _FakeVoice((_) => _result(VoiceIntent.deleteTask,
        reply: "I couldn't find a task called gym."));
    await _open(tester, speech, voice);

    speech.hear('delete gym', isFinal: true);
    await tester.pumpAndSettle();

    expect(find.byType(VoiceSheet), findsOneWidget);
    expect(find.text("I couldn't find a task called gym."), findsOneWidget);
  });

  testWidgets('without speech access the command can still be typed',
      (tester) async {
    final speech = _FakeSpeech(unavailable: SpeechUnavailable.permissionDenied);
    final voice = _FakeVoice((_) => _result(VoiceIntent.showTasks));
    final popped = await _open(tester, speech, voice);

    expect(find.textContaining('Settings'), findsOneWidget);
    // Nothing to send until something is typed.
    final send = find.widgetWithText(FilledButton, 'Send');
    expect(tester.widget<FilledButton>(send).onPressed, isNull);

    await tester.enterText(find.byType(TextField), 'show my tasks');
    await tester.pump();
    await tester.tap(send);
    await tester.pumpAndSettle();

    expect(popped()?.intent, VoiceIntent.showTasks);
  });

  testWidgets('after the recogniser fails mid-listen, typing still works',
      (tester) async {
    final speech = _FakeSpeech();
    final voice = _FakeVoice((_) => _result(VoiceIntent.addTask));
    final popped = await _open(tester, speech, voice);

    speech.fail("Speech recognition isn't working on this device.");
    await tester.pump();

    await tester.enterText(find.byType(TextField), 'add gym');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Send'));
    await tester.pumpAndSettle();

    expect(voice.asked, ['add gym']);
    expect(popped()?.intent, VoiceIntent.addTask);
  });

  // ── Stopping early ─────────────────────────────────────────────────────────
  // The regression: tapping stop waited for a final result that the plugin
  // does not always send, and the sheet sat on "Listening…" for good.

  testWidgets('stopping before anything was heard says so instead of hanging',
      (tester) async {
    final speech = _FakeSpeech();
    final voice = _FakeVoice((_) => _result(VoiceIntent.addTask));
    await _open(tester, speech, voice);

    await tester.tap(find.bySemanticsLabel('Stop listening'));
    await tester.pump();
    expect(speech.stops, 1);
    expect(find.text('Finishing…'), findsOneWidget);

    speech.end();
    await tester.pumpAndSettle();

    expect(find.textContaining("didn't catch anything"), findsOneWidget);
    expect(voice.asked, isEmpty);
  });

  testWidgets('stopping mid-sentence sends what was heard so far',
      (tester) async {
    final speech = _FakeSpeech();
    final voice = _FakeVoice((_) => _result(VoiceIntent.addTask));
    final popped = await _open(tester, speech, voice);

    speech.hear('add gym tomorrow');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Stop listening'));
    await tester.pump();
    speech.end(); // no final result, only "done"
    await tester.pumpAndSettle();

    expect(voice.asked, ['add gym tomorrow']);
    expect(popped()?.intent, VoiceIntent.addTask);
  });

  testWidgets('a final result and "done" together send only once',
      (tester) async {
    final speech = _FakeSpeech();
    final voice = _FakeVoice((_) => _result(VoiceIntent.addTask));
    await _open(tester, speech, voice);

    speech.hear('add gym', isFinal: true);
    speech.end();
    await tester.pumpAndSettle();

    expect(voice.asked, ['add gym']);
  });

  testWidgets('if the recogniser never answers a stop, the sheet still frees up',
      (tester) async {
    final speech = _FakeSpeech();
    final voice = _FakeVoice((_) => _result(VoiceIntent.addTask));
    await _open(tester, speech, voice);

    speech.hear('add gym');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Stop listening'));
    await tester.pump(const Duration(seconds: 5)); // neither final nor done
    await tester.pumpAndSettle();

    expect(voice.asked, ['add gym']);
  });
}

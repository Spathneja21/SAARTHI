import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Why voice input cannot be used on this device right now.
enum SpeechUnavailable {
  /// The user declined the microphone or speech-recognition prompt. iOS never
  /// asks twice, so the fix is in Settings, not another tap on the mic.
  permissionDenied,

  /// No recogniser on this device (some simulators, some Android builds).
  notSupported,
}

/// Hearing and speaking, as the voice UI needs them.
///
/// An interface so widget tests can drive the voice flow with scripted
/// transcripts: the real plugins talk to platform channels, which plain
/// `flutter test` does not have.
abstract class SpeechService {
  /// Prepares the recogniser, asking for microphone and speech permission the
  /// first time. Null when ready; otherwise the reason it cannot be used.
  Future<SpeechUnavailable?> prepare();

  /// Starts listening. [onResult] receives the transcript so far as it grows,
  /// then once more with `isFinal` set. [onError] receives a message fit to
  /// show the user; listening has stopped by then.
  ///
  /// [onDone] fires when listening is over, **whether or not a final result
  /// came**. It is the only signal when the user stops before anything was
  /// recognised, so callers must not wait for a final result alone.
  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String message) onError,
    required void Function() onDone,
  });

  /// Stops listening and delivers what was heard as a final result.
  Future<void> stop();

  /// Stops listening and discards what was heard.
  Future<void> cancel();

  /// Reads [text] aloud. Never throws: a reply that cannot be spoken is still
  /// shown on screen, so failing here must not break the flow.
  Future<void> speak(String text);

  Future<void> stopSpeaking();

  void dispose();
}

/// Phrases the recogniser should expect. Without hints, "add gym" is heard as
/// "add Jim" more often than not.
const _commandPhrases = [
  'add task',
  'remind me to',
  'mark as done',
  'high priority',
  'low priority',
  'medium priority',
  'before',
  'deadline',
  'reschedule',
  'show my tasks',
];

/// On-device speech via Apple's Speech framework (iOS/macOS) or Android's
/// recogniser, and the platform's own voice for replies.
///
/// By default Apple may send audio to its servers to recognise it; setting
/// `onDevice` keeps it on the phone but fails on devices without the offline
/// model, so it is left to the platform to decide.
class DeviceSpeechService implements SpeechService {
  DeviceSpeechService({SpeechToText? speech, FlutterTts? tts})
    : _speech = speech ?? SpeechToText(),
      _tts = tts ?? FlutterTts();

  final SpeechToText _speech;
  final FlutterTts _tts;
  bool _ttsReady = false;

  // The plugin only accepts listeners once, at initialize, so these hold
  // whichever listen() call is current.
  void Function(String message)? _onError;
  void Function()? _onDone;

  @override
  Future<SpeechUnavailable?> prepare() async {
    final ready = await _speech.initialize(
      onError: _handleError,
      onStatus: _handleStatus,
    );
    if (ready) return null;
    return await _speech.hasPermission
        ? SpeechUnavailable.notSupported
        : SpeechUnavailable.permissionDenied;
  }

  @override
  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String message) onError,
    required void Function() onDone,
  }) async {
    _onError = onError;
    _onDone = onDone;
    await stopSpeaking(); // never transcribe our own reply
    var heardWords = false;
    await _speech.listen(
      onResult: (r) {
        // Once the user has started talking, a shorter silence ends the
        // command; until then they get longer to begin.
        if (!heardWords && r.recognizedWords.trim().isNotEmpty) {
          heardWords = true;
          if (_speech.isListening) _speech.changePauseFor(_pauseAfterWords);
        }
        onResult(r.recognizedWords, r.finalResult);
      },
      listenOptions: SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        // Dictation, not confirmation: a command is a whole sentence with
        // pauses in it ("add gym... tomorrow at 7"). Confirmation mode tunes
        // the recogniser for one-word answers and ends at the first pause.
        listenMode: ListenMode.dictation,
        pauseFor: _pauseBeforeWords,
        // Apple's recogniser caps one request at about a minute.
        listenFor: const Duration(seconds: 60),
        contextualPhrases: _commandPhrases,
      ),
    );
  }

  /// Silence allowed before the first word: time to think of what to say.
  static const _pauseBeforeWords = Duration(seconds: 8);

  /// Silence that ends a command once speaking has started. Long enough for a
  /// mid-sentence pause; the stop button sends at once for anyone faster.
  static const _pauseAfterWords = Duration(seconds: 5);

  void _handleError(SpeechRecognitionError error) {
    _onError?.call(describeSpeechError(error.errorMsg));
  }

  /// The plugin reports `done` once listening has ended — after the final
  /// result if there is one, and on its own if there is not (a stop before
  /// any words, or an error it swallows because the user had already stopped).
  void _handleStatus(String status) {
    if (status == SpeechToText.doneStatus) _onDone?.call();
  }

  @override
  Future<void> stop() => _speech.stop();

  @override
  Future<void> cancel() => _speech.cancel();

  @override
  Future<void> speak(String text) async {
    try {
      await _prepareTts();
      await _tts.speak(text);
    } catch (e) {
      debugPrint('Could not speak reply: $e');
    }
  }

  /// After recognition the audio session is left set up for recording, which
  /// on iPhone routes output to the earpiece — the reply comes out as a
  /// whisper from the top of the phone. playAndRecord + defaultToSpeaker sends
  /// it to the loudspeaker while keeping the microphone usable.
  Future<void> _prepareTts() async {
    if (_ttsReady) return;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await _tts.setSharedInstance(true);
      await _tts
          .setIosAudioCategory(IosTextToSpeechAudioCategory.playAndRecord, [
            IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
            IosTextToSpeechAudioCategoryOptions.allowBluetooth,
          ]);
    }
    await _tts.awaitSpeakCompletion(true);
    await _useBestVoice();
    _ttsReady = true;
  }

  /// Replies in a natural female voice rather than whatever iOS defaults to
  /// (often a robotic "compact" one). Keeps the default if none is found.
  Future<void> _useBestVoice() async {
    try {
      final voices = (await _tts.getVoices as List<dynamic>? ?? const [])
          .whereType<Map<dynamic, dynamic>>()
          .map((v) => v.map((k, val) => MapEntry('$k', '$val')))
          .toList();
      final voice = pickReplyVoice(voices);
      if (voice == null) return;
      await _tts.setVoice({
        'name': voice['name']!,
        'locale': voice['locale']!,
        if (voice['identifier'] != null) 'identifier': voice['identifier']!,
      });
      debugPrint(
        'Reply voice: ${voice['name']} (${voice['locale']}, ${voice['quality']})',
      );
    } catch (e) {
      debugPrint('Could not choose a reply voice: $e');
    }
  }

  @override
  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {
      // Nothing was speaking, or TTS is unavailable; either way, nothing to do.
    }
  }

  @override
  void dispose() {
    _speech.cancel();
    _tts.stop();
  }
}

/// Turns the recogniser's error codes into something a person can act on.
///
/// The codes are Android's names, which speech_to_text also uses on iOS.
String describeSpeechError(String code) {
  switch (code) {
    case 'error_no_match':
    case 'error_speech_timeout':
      return "I didn't catch anything. Tap the mic and try again.";
    case 'error_permission':
    case 'error_insufficient_permissions':
      return 'Saarthi needs microphone and speech access. '
          'You can turn it on in Settings.';
    case 'error_network':
    case 'error_network_timeout':
    case 'error_server':
      return 'Speech recognition needs a connection right now. '
          'Check your internet and try again.';
    case 'error_busy':
    case 'error_recognizer_busy':
      return 'The microphone is busy. Try again in a moment.';
    // The recogniser itself cannot start — its speech model is missing or
    // broken. 300 is Apple's "failed to initialize recognizer", which the
    // plugin has no name for; the Simulator's model is often broken this way.
    // Another tap on the mic hits the same wall, so point at the text box.
    case 'error_unknown (300)':
    case 'error_assets_not_installed':
    case 'error_speech_recognizer_disabled':
      return "Speech recognition isn't working on this device. "
          'Type the command below instead.';
    default:
      return "Speech recognition didn't work ($code). Try again.";
  }
}

/// The best female English voice for spoken replies, or null if there is none.
///
/// [voices] is what flutter_tts reports: `name`, `locale`, `quality`
/// (default / enhanced / premium), `gender` (iOS 13+) and `identifier`.
/// Quality matters most, since the compact "default" voices are the robotic
/// ones; among equal quality, Indian English is preferred, then US and UK.
/// Apple's novelty voices (Bubbles, Zarvox...) and the old Eloquence ones
/// (Grandma, Sandy...) are never chosen.
Map<String, String>? pickReplyVoice(List<Map<String, String>> voices) {
  const quality = {'premium': 3, 'enhanced': 2, 'default': 1};
  const locales = ['en-IN', 'en-US', 'en-GB', 'en-AU', 'en-IE', 'en-ZA'];
  // Female voices that some iOS versions report with no gender.
  const knownFemale = {
    'samantha',
    'ava',
    'zoe',
    'allison',
    'susan',
    'karen',
    'moira',
    'tessa',
    'serena',
    'kate',
    'isha',
    'veena',
    'nicky',
    'catherine',
    'stephanie',
  };

  int score(Map<String, String> v) {
    final locale = (v['locale'] ?? '').replaceAll('_', '-');
    final rank = locales.indexOf(locale);
    final localeScore = rank == -1 ? 0 : locales.length - rank;
    return (quality[v['quality']] ?? 0) * 100 + localeScore;
  }

  bool usable(Map<String, String> v) {
    final id = v['identifier'] ?? '';
    final name = (v['name'] ?? '').toLowerCase();
    if (id.contains('speech.synthesis') || id.contains('eloquence')) {
      return false;
    }
    if (!(v['locale'] ?? '').toLowerCase().startsWith('en')) return false;
    final gender = v['gender'];
    if (gender == 'female') return true;
    if (gender == null || gender == 'unspecified') {
      return knownFemale.contains(name.split(' ').first);
    }
    return false;
  }

  final candidates = voices.where(usable).toList()
    ..sort((a, b) => score(b).compareTo(score(a)));
  return candidates.isEmpty ? null : candidates.first;
}

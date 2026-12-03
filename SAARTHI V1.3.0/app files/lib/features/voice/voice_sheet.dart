import '../../core/services/telemetry.dart';
import 'dart:async';
import '../avatar/saarthi_avatar.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api/api_client.dart';
import '../../core/api/dto/voice_dto.dart';
import '../../core/data/repositories/voice_repository.dart';
import '../../core/services/speech_service.dart';
import '../../shared/widgets/live_beam.dart';

enum _Phase { starting, listening, finishing, thinking, idle }

/// Listens for one command, shows the transcript as it is heard, and asks the
/// backend what it means.
///
/// Pops with the [VoiceParseResult] once there is something to act on. When
/// there is not — nothing heard, an unknown command, a task name that matches
/// nothing — it stays open with the reason, so the user can speak again or fix
/// the transcript by typing, rather than being bounced back to the home screen.
/// Typing is also the way in when speech is unavailable (a declined
/// permission, or a simulator without a recogniser).
class VoiceSheet extends StatefulWidget {
  const VoiceSheet({super.key});

  static Future<VoiceParseResult?> show(BuildContext context) {
    return showModalBottomSheet<VoiceParseResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const VoiceSheet(),
    );
  }

  @override
  State<VoiceSheet> createState() => _VoiceSheetState();
}

class _VoiceSheetState extends State<VoiceSheet> {
  late final SpeechService _speech = context.read<SpeechService>();
  late final VoiceRepository _voice = context.read<VoiceRepository>();
  final TextEditingController _transcript = TextEditingController();

  _Phase _phase = _Phase.starting;

  /// Frees the sheet if a stop is never answered by the recogniser.
  Timer? _stopFallback;

  /// Why the sheet is waiting on the user: an error, or the backend's reply
  /// when it could not act.
  String? _message;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void dispose() {
    _stopFallback?.cancel();
    if (_phase == _Phase.listening || _phase == _Phase.finishing) {
      _speech.cancel();
    }
    _transcript.dispose();
    super.dispose();
  }

  Future<void> _listen() async {
    setState(() {
      _phase = _Phase.starting;
      _message = null;
      _transcript.clear();
    });

    final problem = await _speech.prepare();
    if (!mounted) return;
    if (problem != null) {
      setState(() {
        _phase = _Phase.idle;
        _message = switch (problem) {
          SpeechUnavailable.permissionDenied =>
            'Saarthi needs microphone and speech access, which you can turn '
                'on in Settings. You can type the command instead.',
          SpeechUnavailable.notSupported =>
            "Speech recognition isn't available here. Type the command instead.",
        };
      });
      return;
    }

    setState(() => _phase = _Phase.listening);
    Telemetry.event('voice_input', {'where': 'home'});
    await _speech.listen(
      onResult: (text, isFinal) {
        if (!mounted) return;
        setState(() => _transcript.text = text);
        if (isFinal) {
          _stopFallback?.cancel();
          _send();
        }
      },
      onError: (message) {
        if (!mounted) return;
        _stopFallback?.cancel();
        setState(() {
          _phase = _Phase.idle;
          _message = message;
        });
      },
      onDone: _listeningEnded,
    );
  }

  /// Ends listening early. What was heard is sent once the recogniser says it
  /// has finished — or after a few seconds if it never does.
  Future<void> _finishListening() async {
    setState(() => _phase = _Phase.finishing);
    _stopFallback = Timer(const Duration(seconds: 4), _listeningEnded);
    await _speech.stop();
  }

  /// Listening is over. A final result has normally sent the transcript
  /// already; if not, send what was heard so far, or say nothing was.
  void _listeningEnded() {
    _stopFallback?.cancel();
    if (!mounted) return;
    if (_phase != _Phase.listening && _phase != _Phase.finishing) return;
    _send();
  }

  Future<void> _send() async {
    if (_phase == _Phase.thinking) return; // a final result and a tap can race
    final text = _transcript.text.trim();
    if (text.isEmpty) {
      setState(() {
        _phase = _Phase.idle;
        _message = "I didn't catch anything. Tap the mic and try again.";
      });
      return;
    }

    setState(() {
      _phase = _Phase.thinking;
      _message = null;
    });

    try {
      final result = await _voice.parse(text);
      if (!mounted) return;
      final nothingToActOn =
          result.intent == VoiceIntent.unknown ||
          (result.intent.needsTask && result.matches.isEmpty);
      if (nothingToActOn) {
        setState(() {
          _phase = _Phase.idle;
          _message = result.reply;
        });
        unawaited(_speech.speak(result.reply));
        return;
      }
      Navigator.of(context).pop(result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.idle;
        _message = switch (e) {
          ApiUnreachableException() =>
            "Couldn't reach Saarthi's server. Check your connection.",
          ApiException(:final message) => message,
          _ => 'Something went wrong. Try again.',
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final listening = _phase == _Phase.listening;
    final idle = _phase == _Phase.idle;

    return Padding(
      // Lift above the keyboard when the user types a correction.
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SaarthiAvatar(
            size: 110,
            mood: switch (_phase) {
              _Phase.listening => AvatarMood.listening,
              _Phase.finishing || _Phase.thinking => AvatarMood.thinking,
              _Phase.starting || _Phase.idle => AvatarMood.idle,
            },
          ),
          const SizedBox(height: 4),
          Text(switch (_phase) {
            _Phase.starting => 'Getting ready…',
            _Phase.listening => 'Listening…',
            _Phase.finishing => 'Finishing…',
            _Phase.thinking => 'Working it out…',
            _Phase.idle => 'Tap the mic, or type below',
          }, style: theme.textTheme.titleMedium),
          if (listening) ...[
            const SizedBox(height: 4),
            // Listening waits through pauses now, so say how to finish early.
            Text(
              'Tap stop when you’re done',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 20),
          _micButton(theme, listening: listening),
          const SizedBox(height: 20),
          // The beam is the "I'm hearing you" signal, on only while the mic
          // is open. 14 is the text field's corner radius (inputDecorationTheme).
          LiveBeam(
            radius: 14,
            active: listening,
            // Twice Magic UI's pace: listening is urgent, not ambient.
            lap: const Duration(seconds: 3),
            child: TextField(
              controller: _transcript,
              // Editable only while nothing else is writing to it.
              readOnly: !idle,
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.send,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _send(),
              decoration: const InputDecoration(
                hintText: 'Try “add gym tomorrow at 7 PM”',
              ),
            ),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(
              _message!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (idle) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _transcript.text.trim().isEmpty ? null : _send,
                child: const Text('Send'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _micButton(ThemeData theme, {required bool listening}) {
    final busy =
        _phase == _Phase.starting ||
        _phase == _Phase.finishing ||
        _phase == _Phase.thinking;
    final color = listening
        ? theme.colorScheme.error
        : theme.colorScheme.primary;

    return Semantics(
      button: true,
      label: listening ? 'Stop listening' : 'Start listening',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: busy ? null : (listening ? _finishListening : _listen),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: listening ? 0.5 : 0.25),
                blurRadius: listening ? 24 : 10,
                spreadRadius: listening ? 4 : 0,
              ),
            ],
          ),
          child: busy
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Icon(
                  listening ? Icons.stop_rounded : Icons.mic,
                  color: Colors.white,
                  size: 32,
                ),
        ),
      ),
    );
  }
}

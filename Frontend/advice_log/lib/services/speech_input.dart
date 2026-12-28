import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Speaking an entry instead of typing it, recognised on the phone only.
///
/// The microphone is offered only where the phone itself can recognise the
/// language (asked natively: Apple's `supportsOnDeviceRecognition`,
/// Android's on-device recognizer). Listening always requires on-device
/// recognition, so the audio is never sent to Apple, Google or anyone
/// else; where the phone can't do that, there is no microphone button at
/// all rather than a fallback to an online service.
abstract class SpeechInput {
  /// Whether the phone can recognise [localeId] (`en_GB`, `nl_NL`) itself.
  Future<bool> available(String localeId);

  /// Starts listening; [onWords] gets the words so far and whether they
  /// are final. Returns false when it could not start (permission denied).
  Future<bool> start(
    String localeId, {
    required void Function(String words, bool done) onWords,
    required void Function() onStopped,
  });

  Future<void> stop();
}

/// Keeps everything said in one listening session.
///
/// Since iOS 17 the recognizer may drop what it heard so far after a short
/// pause and carry on with only the words after it; the field would then
/// lose the start of the entry. When the words that come in no longer
/// continue the ones before, those are kept and the new ones go after them.
class SpeechTranscript {
  String _kept = '';
  String _last = '';

  /// The whole transcript so far, given the recognizer's latest [words].
  String add(String words) {
    final now = words.trim();
    if (_last.isNotEmpty && now.isNotEmpty && _restarted(_last, now)) {
      _kept = '$_kept$_last ';
    }
    _last = now;
    return '$_kept$now'.trimRight();
  }

  static List<String> _words(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r"[^\p{L}\p{N}' ]", unicode: true), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();

  /// A new segment rather than a revision of the same one: the old one had
  /// a few words, the new one is clearly shorter, and it does not begin the
  /// way the old one did (a revision changes words, it rarely drops most).
  static bool _restarted(String before, String now) {
    final a = _words(before), b = _words(now);
    if (a.length < 3 || b.length >= a.length) return false;
    final same = b.length >= 2 && a.length >= 2
        ? a[0] == b[0] && a[1] == b[1]
        : a[0] == b[0];
    return !same;
  }
}

class DeviceSpeechInput implements SpeechInput {
  static const MethodChannel _channel = MethodChannel('healthlog/speech');

  final SpeechToText _speech = SpeechToText();
  final Map<String, bool> _supported = {};
  bool? _ready;
  void Function()? _onStopped;

  static bool get _mobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  @override
  Future<bool> available(String localeId) async {
    if (!_mobile) return false;
    if (_supported[localeId] case final known?) return known;
    var ok = false;
    try {
      ok =
          await _channel.invokeMethod<bool>('onDeviceSupported', localeId) ??
          false;
    } catch (_) {
      ok = false;
    }
    return _supported[localeId] = ok;
  }

  @override
  Future<bool> start(
    String localeId, {
    required void Function(String words, bool done) onWords,
    required void Function() onStopped,
  }) async {
    // Never without the on-device check: the plugin itself would fall back
    // to an online recognizer on Android.
    if (!await available(localeId)) return false;
    _onStopped = onStopped;
    try {
      // Asks for the microphone and speech permissions the first time.
      _ready ??= await _speech.initialize(
        onStatus: (status) {
          if (status == SpeechToText.doneStatus ||
              status == SpeechToText.notListeningStatus) {
            _finish();
          }
        },
        onError: (_) => _finish(),
      );
      if (_ready != true) {
        _ready = null; // Ask again next time (permission may be given).
        return false;
      }
      final transcript = SpeechTranscript();
      await _speech.listen(
        onResult: (SpeechRecognitionResult r) =>
            onWords(transcript.add(r.recognizedWords), r.finalResult),
        listenOptions: SpeechListenOptions(
          localeId: localeId,
          listenFor: const Duration(minutes: 5),
          pauseFor: const Duration(seconds: 20),
          onDevice: true,
          partialResults: true,
          cancelOnError: true,
          listenMode: ListenMode.dictation,
        ),
      );
      return true;
    } catch (_) {
      _finish();
      return false;
    }
  }

  void _finish() {
    final f = _onStopped;
    _onStopped = null;
    f?.call();
  }

  @override
  Future<void> stop() async {
    try {
      await _speech.stop();
    } catch (_) {}
    _finish();
  }
}

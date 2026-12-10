import 'dart:async';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/app_logger.dart';
import 'android_voice_stream.dart';
import 'speech_service.dart';

/// Listens for a greeting while the assistant is idle.
class WakeWordService {
  WakeWordService(this._speech);

  final SpeechService _speech;
  bool _active = false;
  Timer? _retry;

  AndroidVoiceStream? _androidSession;

  // Keep known speech-recognition variants of Veda. Word boundaries prevent
  // ordinary mentions and longer words such as "Vedanta" from waking the mic.
  static final _greeting = RegExp(
    r"\b(?:hey|hello|hi|yo|hiya|good\s+(?:morning|afternoon|evening|day|night)|"
    r"what(?:['’]s|s|\s+is)\s+up|wassup|sup|howdy|namaste|namaskar|pranam|"
    r"salaam|sat\s+sri\s+akal)[\s,!.?]+(?:veda|vada|wada|vader)\b"
    r'|\byeah[\s,!.?]+vader\b'
    r'|^\s*your[\s,!.?]+vader(?=[\s,!.?]*$)'
    r'|^\s*your[\s,!.?]+vader(?=[\s,!.?]*$)'
    r'|(?:^|\s)(?:नमस्ते|नमस्कार|प्रणाम|हाय|हेलो|हे)[\s,!.?]+'
    r'वेदा(?=$|[\s,!.?:।])',
    caseSensitive: false,
    unicode: true,
  );

  /// Returns the command following a greeting, or null if no greeting matched.
  static String? commandAfterGreeting(String text) {
    final match = _greeting.firstMatch(text);
    if (match == null) return null;
    return text
        .substring(match.end)
        .replaceFirst(RegExp(r'^[\s,!.?:;…।–—-]+'), '')
        .trim();
  }

  void start(void Function(String command) onWake) {
    if (_active) return;
    _active = true;
    AppLogger.info(LogCategory.voice, '[WAKE] Detection enabled');
    if (AndroidVoiceStream.isSupported) {
      unawaited(_startAndroid(onWake));
    } else {
      _schedule(onWake, Duration.zero);
    }
  }

  Future<void> _startAndroid(void Function(String) onWake) async {
    final session = AndroidVoiceStream();
    _androidSession = session;
    try {
      final permission = await Permission.microphone.request();
      if (_androidSession != session) return;
      if (!permission.isGranted) {
        _active = false;
        _androidSession = null;
        AppLogger.warn(
          LogCategory.voice,
          '[WAKE] Microphone permission denied',
        );
        return;
      }
      await session.start((call) async {
        final command = call.method == 'utterance'
            ? commandAfterGreeting((call.arguments as Map)['text'] as String)
            : null;
        if (command == null && call.method != 'failure') return;
        await _stopAndroid(session);
        if (_androidSession != session) return;
        _androidSession = null;
        if (command != null) {
          _active = false;
          AppLogger.info(LogCategory.voice, '[WAKE] Greeting recognized');
          onWake(command);
        } else {
          AppLogger.warn(LogCategory.voice, '[WAKE] Restarting audio stream');
          _retry = Timer(const Duration(seconds: 3), () {
            if (_active) unawaited(_startAndroid(onWake));
          });
        }
      });
    } on Exception catch (error) {
      session.detach();
      if (_androidSession != session) return;
      _androidSession = null;
      _active = false;
      AppLogger.warn(
        LogCategory.voice,
        '[WAKE] Could not start audio stream: $error',
      );
    }
  }

  Future<void> _stopAndroid(AndroidVoiceStream session) async {
    try {
      await session.stop();
    } on PlatformException catch (error) {
      AppLogger.warn(
        LogCategory.voice,
        '[WAKE] Could not stop audio stream: $error',
      );
    }
  }

  void _schedule(void Function(String command) onWake, Duration delay) {
    _retry?.cancel();
    _retry = Timer(delay, () {
      if (!_active) return;
      // Some recognizers end without delivering a result or status callback.
      _retry = Timer(const Duration(seconds: 35), () {
        AppLogger.warn(
          LogCategory.voice,
          '[WAKE] Recognition session timed out',
        );
        unawaited(_speech.cancel());
        _schedule(onWake, const Duration(seconds: 1));
      });
      unawaited(
        _speech.startListening(
          localeId: 'en_IN',
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 2),
          onResult: (text) {
            if (!_active) return;
            final command = commandAfterGreeting(text);
            if (command == null) {
              _schedule(onWake, const Duration(milliseconds: 400));
              return;
            }
            _active = false;
            _retry?.cancel();
            AppLogger.info(LogCategory.voice, '[WAKE] Greeting recognized');
            unawaited(_speech.cancel());
            onWake(command);
          },
          onTimeout: () {
            if (!_active) return;
            final delay = _speech.isAvailable
                ? const Duration(seconds: 1)
                : const Duration(seconds: 10);
            _schedule(onWake, delay);
          },
        ),
      );
    });
  }

  Future<void> stop() async {
    if (!_active) return;
    _active = false;
    _retry?.cancel();
    if (AndroidVoiceStream.isSupported) {
      final session = _androidSession;
      _androidSession = null;
      if (session == null) return;
      await _stopAndroid(session);
    } else {
      await _speech.cancel();
    }
  }
}

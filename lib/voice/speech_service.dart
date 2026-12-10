import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/app_logger.dart';
import 'android_voice_stream.dart';

/// Speech-to-Text wrapper — elder-friendly, tolerant timings.
/// Never throws; all errors surfaced via callbacks.
class SpeechService {
  SpeechService._();
  static final instance = SpeechService._();

  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _isAvailable = false;
  bool _isListening = false;

  bool get isListening => _isListening;
  bool get isAvailable => _isAvailable;
  bool get isStreamingCommand => _androidCommand != null;

  Future<bool>? _initialization;
  Future<void>? _cancellation;
  int _session = 0;
  AndroidVoiceStream? _androidCommand;

  // Per-session state so partial words are never lost if Android fires
  // `done` without `finalResult: true`.
  String _lastPartial = '';
  bool _resultDelivered = false;
  void Function(String text)? _activeOnResult;
  void Function()? _activeOnTimeout;

  /// Initialize speech engine. Returns true if mic is available & permitted.
  Future<bool> initialize() async {
    if (AndroidVoiceStream.isSupported) {
      return (await Permission.microphone.request()).isGranted;
    }
    return _initializePlatform();
  }

  Future<bool> _initializePlatform() => _initialization ??= _initialize()
      .whenComplete(() => _initialization = null);

  Future<bool> _initialize() async {
    try {
      _isAvailable = await _speech.initialize(
        onError: (error) {
          if (_androidCommand != null) return;
          AppLogger.warn(
            LogCategory.lifecycle,
            '[VOICE] STT error: ${error.errorMsg}',
          );
          _isListening = false;
          _flushPendingPartialOnEnd();
        },
        onStatus: (status) {
          if (_androidCommand != null) return;
          AppLogger.info(LogCategory.lifecycle, '[VOICE] STT status: $status');
          if (status == 'notListening' || status == 'done') {
            _isListening = false;
            if (status == 'done') {
              _flushPendingPartialOnEnd();
            }
          }
        },
      );
      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] STT init: available=$_isAvailable',
      );
      return _isAvailable;
    } catch (e) {
      AppLogger.error(LogCategory.lifecycle, '[VOICE] STT init failed: $e');
      _isAvailable = false;
      return false;
    }
  }

  void _flushPendingPartialOnEnd() {
    if (_resultDelivered) return;
    _resultDelivered = true;
    final partial = _lastPartial.trim();
    final onResult = _activeOnResult;
    final onTimeout = _activeOnTimeout;
    _lastPartial = '';
    _activeOnResult = null;
    _activeOnTimeout = null;

    if (partial.isNotEmpty &&
        !_isNoiseTranscript(partial) &&
        onResult != null) {
      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] Recovered partial speech after recognition ended',
      );
      onResult(partial);
    } else {
      onTimeout?.call();
    }
  }

  /// Filter out background noise blips / single-character false triggers.
  bool _isNoiseTranscript(String text) {
    final alnum = text.replaceAll(RegExp(r'[^a-zA-Z\u0900-\u097F0-9]'), '');
    return alnum.length < 2;
  }

  /// Start listening with elder-friendly timings.
  /// Calls [onResult] with final recognized text,
  /// [onPartial] with interim results, and [onTimeout] on speech timeout.
  Future<void> startListening({
    required void Function(String text) onResult,
    void Function(String partial)? onPartial,
    void Function()? onTimeout,
    String localeId = 'hi_IN',
    Duration listenFor = const Duration(seconds: 40),
    Duration pauseFor = const Duration(milliseconds: 1800),
  }) async {
    if (_isListening) return;
    final session = ++_session;
    await _cancellation;
    if (session != _session) return;

    // ── Permission recheck ──
    final useAndroidStream =
        AndroidVoiceStream.isSupported && localeId.startsWith('en');
    if (useAndroidStream || !_isAvailable) {
      final ok = await (useAndroidStream
          ? initialize()
          : _initializePlatform());
      if (!ok) {
        AppLogger.warn(
          LogCategory.lifecycle,
          '[VOICE] Mic unavailable or permission denied',
        );
        if (session == _session) onTimeout?.call();
        return;
      }
    }

    // ── Pre-listening warm-up buffer (150ms) ──
    await Future.delayed(const Duration(milliseconds: 150));

    if (session != _session) return;
    _lastPartial = '';
    _resultDelivered = false;
    _activeOnResult = onResult;
    _activeOnTimeout = onTimeout;
    _isListening = true;

    AppLogger.info(
      LogCategory.lifecycle,
      '[VOICE] STT listening with locale: $localeId',
    );

    if (useAndroidStream) {
      final stream = AndroidVoiceStream();
      _androidCommand = stream;
      try {
        await stream.start((call) async {
          if (_androidCommand != stream || session != _session) return;
          final text = ((call.arguments as Map)['text'] as String).trim();
          if (call.method == 'partial') {
            onPartial?.call(text);
          } else if (call.method == 'command' || call.method == 'failure') {
            stream.detach();
            _androidCommand = null;
            _isListening = false;
            _resultDelivered = true;
            _activeOnResult = null;
            _activeOnTimeout = null;
            if (!_isNoiseTranscript(text)) {
              onResult(text);
            } else {
              onTimeout?.call();
            }
          }
        }, command: true);
      } on Exception catch (error) {
        if (_androidCommand != stream || session != _session) return;
        _androidCommand = null;
        _isListening = false;
        AppLogger.warn(
          LogCategory.voice,
          '[VOICE] Offline capture failed: $error',
        );
        _flushPendingPartialOnEnd();
      }
      return;
    }

    try {
      await _speech.listen(
        onResult: (SpeechRecognitionResult result) {
          if (session != _session || _resultDelivered) return;
          final words = result.recognizedWords.trim();
          if (words.isNotEmpty) {
            _lastPartial = words;
          }
          if (result.finalResult) {
            _isListening = false;
            _resultDelivered = true;
            _activeOnResult = null;
            _activeOnTimeout = null;
            final text = words.isNotEmpty ? words : _lastPartial.trim();
            _lastPartial = '';
            if (text.isNotEmpty && !_isNoiseTranscript(text)) {
              onResult(text);
            } else {
              onTimeout?.call();
            }
          } else if (words.isNotEmpty) {
            onPartial?.call(words);
          }
        },
        listenFor: listenFor,
        pauseFor: pauseFor,
        listenOptions: stt.SpeechListenOptions(
          partialResults: true,
          cancelOnError: false, // don't cancel on timeout, handle gracefully
          listenMode: stt.ListenMode.dictation,
          autoPunctuation: true,
        ),
        localeId: localeId,
      );
    } catch (e) {
      if (session != _session) return;
      _isListening = false;
      AppLogger.error(LogCategory.lifecycle, '[VOICE] Listen failed: $e');
      _flushPendingPartialOnEnd();
    }
  }

  /// Stop listening immediately.
  Future<void> stopListening() async {
    if (!_isListening) return;
    final stream = _androidCommand;
    try {
      if (stream != null) {
        await stream.finish();
        return;
      }
      await _speech.stop();
    } catch (e) {
      AppLogger.error(LogCategory.lifecycle, '[VOICE] Stop failed: $e');
    }
    if (stream != null) {
      final onTimeout = _activeOnTimeout;
      await cancel();
      onTimeout?.call();
    }
    _isListening = false;
  }

  /// Cancel without processing.
  Future<void> cancel() {
    _session++;
    _resultDelivered = true;
    _lastPartial = '';
    _activeOnResult = null;
    _activeOnTimeout = null;
    _isListening = false;
    return _cancellation ??= _cancel().whenComplete(() => _cancellation = null);
  }

  Future<void> _cancel() async {
    final stream = _androidCommand;
    _androidCommand = null;
    try {
      if (stream != null) {
        await stream.stop();
      } else {
        await _speech.cancel();
      }
    } catch (e) {
      AppLogger.warn(LogCategory.voice, '[VOICE] Cancel failed: $e');
    }
  }

  /// Clean up resources.
  void dispose() {
    cancel();
  }
}

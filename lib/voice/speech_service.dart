import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:speech_to_text/speech_recognition_result.dart';
import '../services/app_logger.dart';

/// Speech-to-Text wrapper — elder-friendly, tolerant timings.
/// Never throws; all errors surfaced via callbacks.
class SpeechService {
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _isAvailable = false;
  bool _isListening = false;

  bool get isListening => _isListening;
  bool get isAvailable => _isAvailable;

  bool _isInitializing = false;

  // Per-session state so partial words are never lost if Android fires
  // `done` without `finalResult: true`.
  String _lastPartial = '';
  bool _resultDelivered = false;
  void Function(String text)? _activeOnResult;
  void Function()? _activeOnTimeout;

  /// Initialize speech engine. Returns true if mic is available & permitted.
  Future<bool> initialize() async {
    if (_isInitializing) return _isAvailable;
    _isInitializing = true;
    
    try {
      _isAvailable = await _speech.initialize(
        onError: (error) {
          AppLogger.warn(
            LogCategory.lifecycle,
            '[VOICE] STT error: ${error.errorMsg}',
          );
          _isListening = false;
          _flushPendingPartialOnEnd();
        },
        onStatus: (status) {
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
    } finally {
      _isInitializing = false;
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

    if (partial.isNotEmpty && !_isNoiseTranscript(partial) && onResult != null) {
      AppLogger.info(
        LogCategory.lifecycle,
        '[VEDA_TRACE] 1. STT_RECOVER | text="$partial"',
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
    Duration pauseFor = const Duration(milliseconds: 3500),
  }) async {
    if (_isListening) return; // prevent double-listen

    // ── Permission recheck ──
    if (!_isAvailable) {
      final ok = await initialize();
      if (!ok) {
        AppLogger.warn(
          LogCategory.lifecycle,
          '[VOICE] Mic unavailable or permission denied',
        );
        return;
      }
    }

    // ── Pre-listening warm-up buffer (150ms) ──
    await Future.delayed(const Duration(milliseconds: 150));

    _lastPartial = '';
    _resultDelivered = false;
    _activeOnResult = onResult;
    _activeOnTimeout = onTimeout;
    _isListening = true;

    AppLogger.info(
      LogCategory.lifecycle,
      '[VOICE] STT listening with locale: $localeId',
    );

    try {
      await _speech.listen(
        onResult: (SpeechRecognitionResult result) {
          final words = result.recognizedWords.trim();
          if (words.isNotEmpty) {
            _lastPartial = words;
          }
          if (result.finalResult) {
            _isListening = false;
            if (_resultDelivered) return;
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
      _isListening = false;
      AppLogger.error(LogCategory.lifecycle, '[VOICE] Listen failed: $e');
    }
  }

  /// Stop listening immediately.
  Future<void> stopListening() async {
    if (!_isListening) return;
    try {
      await _speech.stop();
    } catch (e) {
      AppLogger.error(LogCategory.lifecycle, '[VOICE] Stop failed: $e');
    }
    _isListening = false;
  }

  /// Cancel without processing.
  Future<void> cancel() async {
    _resultDelivered = true;
    _lastPartial = '';
    _activeOnResult = null;
    _activeOnTimeout = null;
    try {
      await _speech.cancel();
    } catch (_) {}
    _isListening = false;
  }

  /// Clean up resources.
  void dispose() {
    cancel();
  }
}

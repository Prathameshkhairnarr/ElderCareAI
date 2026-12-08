import 'dart:async';
import 'package:flutter/foundation.dart';
import 'edge_tts_service.dart';
import 'elevenlabs_service.dart';
import 'emotion_tagger.dart';
import 'speech_service.dart';
import 'voice_engine.dart';
import 'ai_brain_service.dart';
import 'action_handler.dart';
import 'language_detector.dart';
import 'conversation_memory.dart';
import 'offline_command_handler.dart';
import 'emergency_detector.dart';
import 'wake_word_service.dart';
import '../services/app_logger.dart';
import '../services/user_memory_service.dart';
import '../services/emergency_service.dart';

/// Voice assistant states.
enum VoiceState { idle, listening, processing, speaking, error }

/// Central voice assistant orchestrator.
/// Manages full lifecycle: tap → permission → listen → STT → AI Brain → Action/Emotion TTS → idle.
/// Supports Voice OS JSON actions: theme, SOS, health profile, module toggle, user name.
///
/// Pipeline:
///   Mic → STT → AI Brain → JSON action? → Execute & Speak confirmation
///                         → Plain text? → EmotionTagger → Emotion TTS → Speaker
class VoiceController extends ChangeNotifier {
  final SpeechService _stt = SpeechService();
  final VoiceEngine _voiceEngine = VoiceEngine();
  final AiBrainService _ai = AiBrainService.instance;
  final WakeWordService _wakeWord = WakeWordService.instance;

  VoiceState _state = VoiceState.idle;
  String _transcript = '';
  String _response = '';
  String _errorMessage = '';
  bool _initialized = false;
  bool _disposed = false;
  bool _busy = false; // guard against rapid taps
  bool _processingInProgress =
      false; // guard against duplicate transcript processing
  bool _preparingVoice = false; // true after AI text arrives, before audio starts

  /// Monotonic counter incremented whenever the user stops/ends/resets voice.
  /// Any in-flight AI or TTS work checks this epoch and aborts if stale.
  int _turnEpoch = 0;

  // ── Continuous conversation mode ──
  bool _isConversationActive = false;
  static const _relistenDelay = Duration(milliseconds: 300);

  // ── Stop keywords — user says these to stop Veda mid-speech ──
  static const _stopKeywords = [
    'stop', 'ruk', 'ruko', 'ruk jao', 'bas', 'chup',
    'band karo', 'band kar', 'shut up', 'quiet', 'enough',
    'bas karo', 'theek hai', 'ok stop', 'rehne do', 'rehne de',
    'mat bolo', 'chup karo', 'band karo na', 'haan theek hai',
    'ok ok', 'okay', 'thik hai', 'accha theek hai', 'nahi',
    'nahi chahiye', 'mat batao', 'jaane do',
  ];

  // ── Wake word phrases to strip from input ──
  static const _wakeWordPrefixes = [
    'hey veda', 'hello veda', 'wassup veda', 'whats up veda',
    'what\'s up veda', 'yo veda', 'hey wada', 'hey vada',
    'hello wada', 'hello vada', 'yo wada', 'yo vada',
  ];

  // ── Emergency detection state ──
  bool _awaitingEmergencyConfirmation = false;

  /// Navigation callback — set by the widget/screen that hosts the assistant.
  /// Used for voice-driven screen navigation (Phase 6).
  void Function(String routeName)? onNavigate;

  /// Last detected language — defaults to English (en_IN) so Android STT
  /// cleanly transcribes both English and Romanized Hinglish.
  DetectedLanguage _lastLanguage = DetectedLanguage.english;

  // ── Getters ──
  VoiceState get state => _state;
  String get transcript => _transcript;
  String get response => _response;
  String get errorMessage => _errorMessage;
  bool get isIdle => _state == VoiceState.idle;
  bool get isListening => _state == VoiceState.listening;
  bool get isProcessing => _state == VoiceState.processing;
  bool get isPreparingVoice => _preparingVoice;
  bool get isSpeaking => _state == VoiceState.speaking;
  bool get hasError => _state == VoiceState.error;

  /// Whether continuous conversation mode is active.
  bool get isConversationActive => _isConversationActive;

  /// Whether AI mode is active (Gemini configured).
  bool get isAiEnabled => _ai.isAiEnabled;

  /// Conversation turn count.
  int get conversationLength => ConversationMemory.instance.length;

  // ── Initialize ──
  Future<bool> _ensureInit() async {
    if (_initialized) return true;
    try {
      final sttReady = await _stt.initialize();
      await _voiceEngine.initialize();
      await ActionHandler.instance.loadUserName();
      await UserMemoryService.instance.load();
      _initialized = sttReady;
      if (sttReady) {
        // Pre-warm AI & TTS connections and med/vitals caches in background
        unawaited(_ai.warmUp());
        unawaited(ElevenLabsService.instance.warmUp());
        unawaited(EdgeTtsService.instance.warmUp());
      } else {
        _setError(
          'Microphone not available. Please grant microphone permission in Settings.',
        );
      }
      return sttReady;
    } catch (e) {
      AppLogger.error(LogCategory.lifecycle, '[VOICE] Init failed: $e');
      _setError('Voice assistant could not start.');
      return false;
    }
  }

  // ══════════════════════════════════════════════════════
  //  GREETING — spoken when AI Doctor screen opens
  // ══════════════════════════════════════════════════════

  bool _greetingSpoken = false;

  /// Speak a warm doctor greeting when the screen opens.
  /// Only speaks once per controller lifecycle.
  Future<void> speakGreeting() async {
    if (_greetingSpoken || _disposed) return;
    _greetingSpoken = true;

    final epoch = _turnEpoch;
    final ready = await _ensureInit();
    if (!ready || _disposed || epoch != _turnEpoch) return;

    const greeting =
        'नमस्ते! मैं वेदा हूँ। बताइए, आज आपकी तबीयत कैसी है? मैं क्या मदद कर सकती हूँ?';
    _response = greeting;
    _setState(VoiceState.speaking);

    try {
      await _voiceEngine.speakWithEmotion(
        greeting,
        'hi-IN',
        EmotionTag.reassurance,
      );
    } catch (e) {
      AppLogger.error(LogCategory.lifecycle, '[VOICE] Greeting error: $e');
    }

    if (!_disposed && epoch == _turnEpoch && _state == VoiceState.speaking) {
      _setState(VoiceState.idle);
    }
  }

  // ══════════════════════════════════════════════
  //  PRIMARY ACTION — Tap to listen/stop
  // ══════════════════════════════════════════════

  /// Called when user taps the mic button — starts continuous conversation.
  Future<void> onMicTap() async {
    if (_busy) return; // prevent rapid tap race conditions
    _busy = true;

    try {
      switch (_state) {
        case VoiceState.idle:
        case VoiceState.error:
          _pauseWakeWord();
          _isConversationActive = false; // Manual mic control — user taps when ready to speak
          await _startListening();
          break;
        case VoiceState.listening:
          await _stopListening();
          break;
        case VoiceState.speaking:
          // Tapping during speech stops TTS
          _isConversationActive = false;
          await _stopSpeaking();
          break;
        case VoiceState.processing:
          // Allow cancellation during processing — force reset
          AppLogger.info(LogCategory.lifecycle, '[VOICE] Tap during processing — force reset');
          _turnEpoch++;
          _processingInProgress = false;
          _preparingVoice = false;
          _isConversationActive = false;
          await _stt.cancel();
          await _voiceEngine.stop();
          _setState(VoiceState.idle);
          break;
      }
    } finally {
      _busy = false;
    }
  }

  /// Start continuous conversation mode.
  /// After each AI response, the assistant automatically re-listens.
  Future<void> startConversation() async {
    _isConversationActive = true;
    notifyListeners();
    AppLogger.info(
      LogCategory.lifecycle,
      '[VOICE] Continuous conversation mode STARTED',
    );
    await _startListening();
  }

  /// Stop continuous conversation mode.
  void stopConversation() {
    _turnEpoch++;
    _isConversationActive = false;
    _processingInProgress = false;
    _preparingVoice = false;
    _busy = false;
    _stt.cancel();
    _voiceEngine.stop();
    _setState(VoiceState.idle);
    AppLogger.info(
      LogCategory.lifecycle,
      '[VOICE] Continuous conversation mode STOPPED',
    );
  }

  // ── Listen ──
  Future<void> _startListening() async {
    final ready = await _ensureInit();
    if (!ready) return;

    _transcript = '';
    _response = '';
    _errorMessage = '';
    _setState(VoiceState.listening);

    // Use the last detected language to hint STT locale
    final sttLocale = LanguageDetector.sttLocale(_lastLanguage);

    await _stt.startListening(
      onResult: (text) {
        _transcript = text;
        notifyListeners();
        _processTranscript(text);
      },
      onPartial: (partial) {
        _transcript = partial;
        notifyListeners();
      },
      onTimeout: () {
        // User did not speak or turned off mic — quietly return to idle without any popup
        AppLogger.info(
          LogCategory.lifecycle,
          '[VOICE] STT timeout — returning to idle silently',
        );
        _transcript = '';
        _response = '';
        if (!_disposed && _state == VoiceState.listening) {
          _setState(VoiceState.idle);
        }
      },
      localeId: sttLocale,
    );
  }

  Future<void> _stopListening() async {
    _isConversationActive = false;
    final pending = _transcript.trim();
    if (pending.isNotEmpty) {
      await _stt.stopListening();
      _processTranscript(pending);
    } else {
      await _stt.cancel();
      _response = '';
      _setState(VoiceState.idle);
    }
  }

  // ══════════════════════════════════════════════
  //  AI-POWERED PROCESSING PIPELINE
  // ══════════════════════════════════════════════

  void _processTranscript(String text) async {
    // ── Debounce: prevent duplicate processing from rapid STT callbacks ──
    if (_processingInProgress) {
      AppLogger.warn(
        LogCategory.lifecycle,
        '[VOICE] Ignoring duplicate _processTranscript call',
      );
      return;
    }

    if (text.trim().isEmpty) {
      _response = '';
      _setState(VoiceState.idle);
      return;
    }

    // ── Check for stop commands — user wants Veda to stop ──
    final lowerText = text.toLowerCase().trim();
    if (_isStopCommand(lowerText)) {
      AppLogger.info(LogCategory.lifecycle, '[VOICE] Stop command detected: "$text"');
      _isConversationActive = false;
      await _voiceEngine.stop();
      _response = '';
      _setState(VoiceState.idle);
      _resumeWakeWord();
      return;
    }

    // ── Strip wake word prefix ("hey veda mujhe bukhar hai" → "mujhe bukhar hai") ──
    text = _stripWakeWordPrefix(text);
    if (text.isEmpty) {
      // User only said the wake word — just start listening for the real query
      await _startListening();
      return;
    }

    _processingInProgress = true;
    final epoch = _turnEpoch;
    _setState(VoiceState.processing);

    // ── Stop STT immediately — mic must be off during processing/speaking ──
    await _stt.cancel();
    if (_disposed || epoch != _turnEpoch) {
      _processingInProgress = false;
      return;
    }

    try {
      await _processTranscriptInner(text, epoch);
    } catch (e) {
      if (_disposed || epoch != _turnEpoch) return;
      AppLogger.error(LogCategory.lifecycle, '[VOICE] Pipeline error: $e');
      _response = "Kuch gadbad ho gayi. Dobara try karein.";
      try {
        await _speakResponse(_response, 'hi-IN', epoch);
      } catch (_) {}
    } finally {
      _processingInProgress = false;
      // Safety net: ensure we always return to idle if state got stuck
      if (!_disposed && _state == VoiceState.processing) {
        _setState(VoiceState.idle);
      }
    }
  }

  /// Inner processing logic — separated so the outer method can add
  /// timeout + error safety net around it.
  Future<void> _processTranscriptInner(String text, int epoch) async {
    if (_disposed || epoch != _turnEpoch) return;
    // ── Detect language ──
    final detected = LanguageDetector.detect(text);
    _lastLanguage = detected;
    final ttsLocale = LanguageDetector.ttsLocale(detected);

    AppLogger.info(
      LogCategory.lifecycle,
      '[VEDA_TRACE] 2. LANG_DETECT  | lang=${detected.name} | tts=$ttsLocale | input="$text"',
    );

    // ── Step 0: Emergency detection (highest priority) ──
    final emergency = EmergencyDetector.detect(text);
    if (emergency.isEmergency) {
      final isHindi = detected != DetectedLanguage.english;

      if (_awaitingEmergencyConfirmation) {
        // User confirmed emergency — check for "haan", "yes", "ha"
        final lowerText = text.toLowerCase();
        if (lowerText.contains('haan') ||
            lowerText.contains('yes') ||
            lowerText.contains('ha ') ||
            lowerText.contains('haa') ||
            lowerText.contains('ok') ||
            lowerText.contains('bhejo')) {
          _awaitingEmergencyConfirmation = false;
          EmergencyService().triggerSOS();
          _response = isHindi
              ? 'एस ओ एस अलर्ट भेज दिया गया है। आपके परिवार को तुरंत सूचना मिल जाएगी।'
              : 'SOS has been sent. Your emergency contacts will be alerted.';
          await _speakResponse(_response, ttsLocale, epoch);
          return;
        } else {
          _awaitingEmergencyConfirmation = false;
          _response = isHindi
              ? 'ठीक है, एस ओ एस नहीं भेजा गया। अगर कोई भी मदद चाहिए तो मुझे बताइए।'
              : 'OK, SOS not sent. Let me know if you need help.';
          await _speakResponse(_response, ttsLocale, epoch);
          return;
        }
      }

      // First detection — ask for confirmation
      _awaitingEmergencyConfirmation = true;
      _response = EmergencyDetector.getConfirmationPrompt(emergency, isHindi);
      await _speakResponse(_response, ttsLocale, epoch);
      return;
    } else {
      // Reset if user says something normal
      _awaitingEmergencyConfirmation = false;
    }

    // ── Step 1: Offline commands (instant, no network) ──
    try {
      final offlineResult = await OfflineCommandHandler.instance.tryHandle(
        text,
        detected,
      );
      if (offlineResult != null) {
        if (offlineResult.spokenResponse != null) {
          _response = offlineResult.spokenResponse!;
        }

        if (offlineResult.actionJson != null) {
          AppLogger.info(LogCategory.lifecycle, '[VOICE] Offline JSON action detected');
          final action = ActionHandler.parseAction(offlineResult.actionJson!);
          if (action != null) {
             final isHindi = detected != DetectedLanguage.english;
             await ActionHandler.instance.execute(
               action,
               hindi: isHindi,
             );
          }
        }

        AppLogger.info(
          LogCategory.lifecycle,
          '[VOICE] Offline command processed: "$_response"',
        );

        // Handle navigation if offline command requests it
        if (offlineResult.navigateTo != null && onNavigate != null) {
          onNavigate!(offlineResult.navigateTo!);
        }

        if (_response.isNotEmpty) {
          await _speakResponse(_response, ttsLocale, epoch);
        }
        return;
      }
    } catch (e) {
      AppLogger.warn(
        LogCategory.lifecycle,
        '[VOICE] Offline handler error: $e',
      );
    }

    if (_disposed || epoch != _turnEpoch) return;

    // ── AI Brain (with automatic fallback) ──
    try {
      final aiResponse = await _ai.generateResponse(text, language: detected);
      if (_disposed || epoch != _turnEpoch) return;

      _response = aiResponse.text;
      // Show the text reply immediately (~2-3s) while voice audio prepares.
      if (!ActionHandler.isActionResponse(_response)) {
        notifyListeners();
      }

      AppLogger.info(
        LogCategory.lifecycle,
        '[VEDA_TRACE] 5. AI_RESPONSE  | source=${aiResponse.source} | emotion=${aiResponse.emotion.name} | reply="$_response"',
      );

      // ── Check if response is a JSON action ──
      if (ActionHandler.isActionResponse(_response)) {
        final action = ActionHandler.parseAction(_response);
        if (action != null) {
          final isHindi = detected != DetectedLanguage.english;
          final result = await ActionHandler.instance.execute(
            action,
            hindi: isHindi,
          );
          if (_disposed || epoch != _turnEpoch) return;
          _response = result.spokenResponse;
          await _speakResponse(_response, ttsLocale, epoch);
          return;
        }
      }

      // ── Normal text response → speak with emotion ──
      await _speakWithEmotion(_response, ttsLocale, aiResponse.emotion, epoch);
    } catch (e) {
      if (_disposed || epoch != _turnEpoch) return;
      AppLogger.error(LogCategory.lifecycle, '[VOICE] Process error: $e');
      _response = detected == DetectedLanguage.english
          ? "Something went wrong. Please try again."
          : "Kuch gadbad ho gayi. Dobara try karein.";
      await _speakResponse(_response, ttsLocale, epoch);
    }
  }

  // ── Speak with emotion ──
  Future<void> _speakWithEmotion(
    String text,
    String locale,
    dynamic emotion, [
    int? epoch,
  ]) async {
    final activeEpoch = epoch ?? _turnEpoch;
    if (_disposed || activeEpoch != _turnEpoch) return;
    // ── Ensure STT is stopped before speaking ──
    await _stt.cancel();
    if (_disposed || activeEpoch != _turnEpoch) return;
    _preparingVoice = true;
    notifyListeners();
    try {
      // Keep UI out of "Thinking..." once reply text is ready; switch to Speaking on playback.
      await _voiceEngine.speakWithEmotion(
        text,
        locale,
        emotion,
        onPlaybackStarted: () {
          _preparingVoice = false;
          if (!_disposed && activeEpoch == _turnEpoch) {
            _setState(VoiceState.speaking);
          }
        },
      );
    } catch (e) {
      AppLogger.error(LogCategory.lifecycle, '[VOICE] Speak error: $e');
    } finally {
      _preparingVoice = false;
    }
    // After speaking: auto-relisten or idle
    await _afterSpeaking(activeEpoch);
  }

  // ── Speak (plain, for fallback/retry) ──
  Future<void> _speakResponse(String text, String locale, [int? epoch]) async {
    final activeEpoch = epoch ?? _turnEpoch;
    if (_disposed || activeEpoch != _turnEpoch) return;
    // ── Ensure STT is stopped before speaking ──
    await _stt.cancel();
    if (_disposed || activeEpoch != _turnEpoch) return;
    _preparingVoice = true;
    notifyListeners();
    try {
      await _voiceEngine.speak(
        text,
        locale,
        onPlaybackStarted: () {
          _preparingVoice = false;
          if (!_disposed && activeEpoch == _turnEpoch) {
            _setState(VoiceState.speaking);
          }
        },
      );
    } catch (e) {
      AppLogger.error(LogCategory.lifecycle, '[VOICE] Speak error: $e');
    } finally {
      _preparingVoice = false;
    }
    // After speaking: auto-relisten or idle
    await _afterSpeaking(activeEpoch);
  }

  /// Post-speaking handler: auto-relisten in conversation mode, else idle.
  Future<void> _afterSpeaking([int? epoch]) async {
    final activeEpoch = epoch ?? _turnEpoch;
    if (_disposed || activeEpoch != _turnEpoch || _state != VoiceState.speaking) {
      return;
    }

    if (_isConversationActive) {
      // Brief delay to prevent mic from picking up TTS audio tail
      await Future.delayed(_relistenDelay);
      if (!_disposed &&
          activeEpoch == _turnEpoch &&
          _isConversationActive &&
          _state == VoiceState.speaking) {
        AppLogger.info(
          LogCategory.lifecycle,
          '[VOICE] Auto-relisten (conversation mode)',
        );
        await _startListening();
      }
    } else {
      _setState(VoiceState.idle);
      _resumeWakeWord();
    }
  }

  Future<void> _stopSpeaking() async {
    _turnEpoch++;
    await _voiceEngine.stop();
    _isConversationActive = false;
    _processingInProgress = false;
    _preparingVoice = false;
    _setState(VoiceState.idle);
    _resumeWakeWord();
  }

  /// Force reset — unstick the controller from any stuck state.
  /// Does NOT resume wake word — caller must handle that separately.
  void forceReset() {
    AppLogger.warn(LogCategory.lifecycle, '[VOICE] Force reset triggered');
    _turnEpoch++;
    _busy = false;
    _processingInProgress = false;
    _preparingVoice = false;
    _isConversationActive = false;
    _stt.cancel();
    _voiceEngine.stop();
    // _wakeWord.stop();
    if (!_disposed) {
      _setState(VoiceState.idle);
    }
  }

  // ══════════════════════════════════════════════
  //  STOP COMMAND DETECTION
  // ══════════════════════════════════════════════

  bool _isStopCommand(String text) {
    for (final keyword in _stopKeywords) {
      if (text == keyword || 
          text.contains(keyword) ||
          text.startsWith('$keyword ') || 
          text.endsWith(' $keyword')) {
        return true;
      }
    }
    return false;
  }

  /// Strip wake word prefix AND any background chatter before the wake word
  /// (e.g. "noise hey veda mujhe bukhar hai" → "mujhe bukhar hai").
  String _stripWakeWordPrefix(String text) {
    final lower = text.toLowerCase().trim();
    for (final prefix in _wakeWordPrefixes) {
      final idx = lower.indexOf(prefix);
      if (idx != -1) {
        final stripped = text.substring(idx + prefix.length).trim();
        AppLogger.info(
          LogCategory.lifecycle,
          '[VEDA_TRACE] 1. WAKE_HANDOFF | phrase="$prefix" | user_speech="$stripped"',
        );
        return stripped;
      }
    }
    return text;
  }

  // ══════════════════════════════════════════════
  //  WAKE WORD INTEGRATION
  // ══════════════════════════════════════════════

  Future<void> startWakeWordDetection() async {
    _wakeWord.onWakeWordDetected = (String text) async {
      if (_disposed || _state != VoiceState.idle) return;
      final stripped = _stripWakeWordPrefix(text);
      if (stripped.trim().isNotEmpty) {
        AppLogger.info(
          LogCategory.lifecycle,
          '[VOICE] Wake word + command detected: "$stripped"',
        );
        _transcript = stripped;
        notifyListeners();
        _processTranscript(stripped);
      } else {
        AppLogger.info(
          LogCategory.lifecycle,
          '[VOICE] Wake word detected — opening mic',
        );
        await Future.delayed(const Duration(milliseconds: 200));
        if (!_disposed && _state == VoiceState.idle) {
          await _startListening();
        }
      }
    };
    await _wakeWord.start();
  }

  /// Stop wake word detection.
  void stopWakeWordDetection() {
    _wakeWord.stop();
  }

  void _pauseWakeWord() {
    _wakeWord.stop();
  }

  void _resumeWakeWord() {
    if (!_disposed && !_isConversationActive && _state == VoiceState.idle) {
      _wakeWord.resume();
    }
  }

  // ── State helpers ──
  void _setState(VoiceState newState) {
    _state = newState;
    notifyListeners();
  }

  void _setError(String msg) {
    _errorMessage = msg;
    _setState(VoiceState.error);

    // Auto-clear error after 5 seconds
    Future.delayed(const Duration(seconds: 5), () {
      if (_state == VoiceState.error) {
        _setState(VoiceState.idle);
      }
    });
  }

  /// Reset to idle state.
  void reset() {
    _turnEpoch++;
    _stt.cancel();
    _voiceEngine.stop();
    _transcript = '';
    _response = '';
    _errorMessage = '';
    _busy = false;
    _processingInProgress = false;
    _preparingVoice = false;
    _isConversationActive = false;
    _ai.clearMemory();
    if (!_disposed) {
      _setState(VoiceState.idle);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _turnEpoch++;
    _isConversationActive = false;
    _processingInProgress = false;
    _wakeWord.stop();
    _stt.dispose();
    _voiceEngine.dispose();
    super.dispose();
  }
}

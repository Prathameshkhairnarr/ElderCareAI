import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../config/api_config.dart';
import '../services/app_logger.dart';
import 'azure_tts_service.dart';
import 'edge_tts_service.dart';
import 'elevenlabs_service.dart';
import 'google_tts_service.dart';
import 'tts_service.dart';
import 'emotion_tagger.dart' show EmotionTag;
import 'language_detector.dart';

/// Which TTS engine was used for the last utterance.
enum VoiceEngineType { edgeTts, azureTts, elevenLabs, flutterTts }

/// Multi-engine voice: ElevenLabs → Edge TTS → on-device flutter_tts.
///
/// Guarantees:
///   - No audio overlap — stops previous audio before new speech
///   - Debounce protection — ignores rapid-fire calls within 300ms
///   - Full logging — engine used, fallback reason, response time
///
/// Usage:
/// ```dart
/// final engine = VoiceEngine();
/// await engine.initialize();
/// await engine.speak('Namaste!', 'hi-IN');
/// ```
class VoiceEngine {
  final TtsService _tts = TtsService();
  final ElevenLabsService _elevenLabs = ElevenLabsService.instance;
  final AzureTtsService _azureTts = AzureTtsService.instance;
  final EdgeTtsService _edgeTts = EdgeTtsService.instance;
  final GoogleTtsService _googleTts = GoogleTtsService.instance;
  final AudioPlayer _audioPlayer = AudioPlayer();

  final bool isMaleVoice;

  VoiceEngine({this.isMaleVoice = false});

  bool _initialized = false;
  bool _isSpeaking = false;
  bool _disposed = false;

  /// Monotonic counter incremented on every stop/dispose/new-speak so an
  /// in-flight TTS synthesis never starts playing after the user cancelled.
  int _speechEpoch = 0;

  /// Debounce guard — minimum gap between speak() calls.
  DateTime _lastSpeakTime = DateTime(2000);
  static const _debounceMs = 150;

  /// Temporary file path for neural TTS audio playback.
  String? _tempDir;

  /// Diagnostics counters.
  int _totalCalls = 0;
  int _azureSuccesses = 0;
  int _elevenLabsSuccesses = 0;
  int _fallbackCount = 0;

  /// Set once an Edge TTS server/WebSocket 403/500 failure is seen this session
  /// so we don't add latency on every sentence before falling back.
  bool _edgeTtsBlocked = false;

  /// Set once an ElevenLabs key/quota failure is seen so we don't hammer a
  /// dead key on every sentence (each failed call still costs latency).
  bool _elevenLabsBlocked = false;

  bool get isSpeaking => _isSpeaking;
  int get totalCalls => _totalCalls;
  int get azureSuccesses => _azureSuccesses;
  int get elevenLabsSuccesses => _elevenLabsSuccesses;
  int get fallbackCount => _fallbackCount;

  // ══════════════════════════════════════════════════════
  //  INITIALIZATION
  // ══════════════════════════════════════════════════════

  /// Initialize all TTS engines.
  Future<void> initialize() async {
    if (_initialized) return;

    // ── Initialize flutter_tts as final fallback ──
    await _tts.initialize();

    // Get temp directory for neural TTS audio files
    try {
      final dir = await getTemporaryDirectory();
      _tempDir = dir.path;
    } catch (e) {
      AppLogger.warn(
        LogCategory.lifecycle,
        '[VOICE] Could not get temp dir: $e — neural TTS cache disabled',
      );
    }

    _initialized = true;

    final edgeTtsStatus = _edgeTts.isConfigured
        ? 'ENABLED'
        : 'DISABLED (no endpoint)';
    final azureStatus = _azureTts.isConfigured
        ? 'ENABLED'
        : 'DISABLED (no key)';
    final elevenLabsStatus = _elevenLabs.isConfigured
        ? 'ENABLED'
        : 'DISABLED (no key)';

    AppLogger.info(
      LogCategory.lifecycle,
      '[VOICE] VoiceEngine initialized — '
      'Edge TTS $edgeTtsStatus, '
      'Azure $azureStatus, '
      'ElevenLabs $elevenLabsStatus, '
      'flutter_tts ENABLED (final fallback)',
    );
  }

  // ══════════════════════════════════════════════════════
  //  PUBLIC SPEAK METHODS
  // ══════════════════════════════════════════════════════

  /// Speak text with automatic engine selection and cascading fallback.
  ///
  /// Flow:
  ///   1. Stop previous audio
  ///   2. Debounce check
  ///   3. Edge TTS (hi-IN-SwaraNeural) — only engine
  Future<void> speak(
    String text,
    String locale, {
    EmotionTag emotion = EmotionTag.neutral,
    VoidCallback? onPlaybackStarted,
  }) async {
    if (text.trim().isEmpty) return;

    // ── Debounce guard ──
    final now = DateTime.now();
    if (now.difference(_lastSpeakTime).inMilliseconds < _debounceMs) {
      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] VoiceEngine debounced — too rapid',
      );
      return;
    }
    _lastSpeakTime = now;

    // ── Stop previous audio (single pass — no double stop) ──
    await stop();
    if (_disposed) return;

    final epoch = _speechEpoch;
    _totalCalls++;
    _isSpeaking = true;

    // ── Primary: ElevenLabs (Simran) — exact same expressive Hindi/English voice ──
    if (_elevenLabs.isConfigured && !_elevenLabsBlocked) {
      final ok = await _tryElevenLabs(
        text,
        epoch,
        emotion: emotion,
        onPlaybackStarted: onPlaybackStarted,
      );
      if (_disposed || epoch != _speechEpoch) {
        _isSpeaking = false;
        return;
      }
      if (ok) {
        _isSpeaking = false;
        return;
      }
    }

    // ── Secondary fallback: Edge TTS (with emotion prosody) ──
    if (!_edgeTtsBlocked) {
      final success = await _tryEdgeTts(
        text,
        locale,
        epoch,
        emotion: emotion,
        onPlaybackStarted: onPlaybackStarted,
      );
      if (_disposed || epoch != _speechEpoch) {
        _isSpeaking = false;
        return;
      }
      if (success) {
        _isSpeaking = false;
        return;
      }
    }

    // ── Fallback: on-device Google neural TTS (reads Devanagari natively) ──
    AppLogger.warn(
      LogCategory.lifecycle,
      '[VOICE] Cloud TTS unavailable → using on-device flutter_tts (hi-IN/en-IN)',
    );
    try {
      if (!_disposed && epoch == _speechEpoch) {
        onPlaybackStarted?.call();
        if (emotion == EmotionTag.neutral) {
          await _tts.speakInLanguage(text, locale);
        } else {
          await _tts.speakWithEmotion(text, locale, emotion);
        }
      }
    } catch (e) {
      AppLogger.warn(LogCategory.lifecycle, '[VOICE] Device TTS failed: $e');
    }
    _isSpeaking = false;
  }

  /// Speak with emotion-aware voice modulation.
  Future<void> speakWithEmotion(
    String text,
    String locale,
    dynamic emotion, {
    VoidCallback? onPlaybackStarted,
  }) async {
    final tag = emotion is EmotionTag ? emotion : EmotionTag.neutral;
    await speak(
      text,
      locale,
      emotion: tag,
      onPlaybackStarted: onPlaybackStarted,
    );
  }

  // ══════════════════════════════════════════════════════
  //  AZURE ENGINE
  // ══════════════════════════════════════════════════════

  // ══════════════════════════════════════════════════════
  //  EDGE TTS ENGINE (PRIMARY — replaces Azure)
  // ══════════════════════════════════════════════════════

  /// Split [text] into `(firstSentence, rest)` for parallel pipelined TTS
  /// so playback starts as soon as the first sentence is ready.
  static (String, String?) _splitFirstSentence(String text) {
    final trimmed = text.trim();
    final match = RegExp(r'^(.{12,}?[.!?।])\s+(.{12,})$', dotAll: true)
        .firstMatch(trimmed);
    if (match == null) return (trimmed, null);
    return (match.group(1)!.trim(), match.group(2)!.trim());
  }

  /// Attempt to synthesize and play via Edge TTS (free Microsoft Neural voices).
  /// Modulates prosody by [emotion] and pipelines multi-sentence replies so
  /// playback begins as soon as sentence 1 arrives.
  Future<bool> _tryEdgeTts(
    String text,
    String locale,
    int epoch, {
    EmotionTag emotion = EmotionTag.neutral,
    VoidCallback? onPlaybackStarted,
  }) async {
    final stopwatch = Stopwatch()..start();

    final detectedLang = locale.startsWith('hi')
        ? DetectedLanguage.hindi
        : DetectedLanguage.english;
    final voiceName = isMaleVoice
        ? (detectedLang == DetectedLanguage.hindi
            ? 'hi-IN-MadhurNeural'
            : 'en-IN-PrabhatNeural')
        : (detectedLang == DetectedLanguage.hindi
            ? 'hi-IN-SwaraNeural'
            : 'en-IN-NeerjaExpressiveNeural');

    try {
      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] Using Edge TTS voice=$voiceName emotion=${emotion.name} — '
        '"${text.length > 50 ? '${text.substring(0, 50)}...' : text}"',
      );

      final (part1, part2) = _splitFirstSentence(text);
      if (part2 != null) {
        final future1 = _edgeTts.synthesize(
          part1,
          voiceName: voiceName,
          emotion: emotion,
        );
        final future2 = _edgeTts.synthesize(
          part2,
          voiceName: voiceName,
          emotion: emotion,
        );
        // Prevent unhandled error if playback cancels before future2 is awaited
        unawaited(future2.catchError((_) => Uint8List(0)));

        final bytes1 = await future1;
        stopwatch.stop();
        if (_disposed || epoch != _speechEpoch) return false;

        await _playAudioBytes(bytes1, onPlaybackStarted: onPlaybackStarted);
        if (_disposed || epoch != _speechEpoch) return true;

        final bytes2 = await future2;
        if (_disposed || epoch != _speechEpoch || bytes2.isEmpty) return true;

        await _playAudioBytes(bytes2);
      } else {
        final audioBytes = await _edgeTts.synthesize(
          part1,
          voiceName: voiceName,
          emotion: emotion,
        );
        stopwatch.stop();
        if (_disposed || epoch != _speechEpoch) return false;

        await _playAudioBytes(audioBytes, onPlaybackStarted: onPlaybackStarted);
      }

      _azureSuccesses++; // reuse counter (same voices)

      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] Edge TTS playback complete — ${stopwatch.elapsedMilliseconds}ms TTFA',
      );
      return true;
    } on EdgeTtsException catch (e) {
      stopwatch.stop();
      _fallbackCount++;
      if (e.reason == EdgeTtsFailReason.serverError) {
        _edgeTtsBlocked = true;
      }

      AppLogger.warn(
        LogCategory.lifecycle,
        '[VOICE] Edge TTS failed (${e.reason.name}) → trying next engine — '
        '${stopwatch.elapsedMilliseconds}ms — ${e.message}',
      );
      return false;
    } catch (e) {
      stopwatch.stop();
      _fallbackCount++;

      AppLogger.warn(
        LogCategory.lifecycle,
        '[VOICE] Edge TTS unexpected error → trying next engine — $e',
      );
      return false;
    }
  }

  // ══════════════════════════════════════════════════════
  //  AZURE ENGINE (LEGACY — kept as fallback)
  // ══════════════════════════════════════════════════════

  /// Attempt to synthesize and play via Azure Neural TTS.
  /// Dynamically selects SSML language and voice based on [locale].
  /// Returns true on success, false on any failure (triggering next fallback).
  Future<bool> _tryAzure(String text, String locale) async {
    final stopwatch = Stopwatch()..start();

    // Map locale to Azure SSML language and voice
    final detectedLang = locale.startsWith('hi')
        ? DetectedLanguage.hindi
        : DetectedLanguage.english;
    final ssmlLang = LanguageDetector.azureSsmlLang(detectedLang);
    final voiceName = isMaleVoice
        ? (detectedLang == DetectedLanguage.hindi ? 'hi-IN-MadhurNeural' : 'en-IN-PrabhatNeural')
        : LanguageDetector.azureVoiceName(detectedLang);

    try {
      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] Using Azure voice=$voiceName lang=$ssmlLang — '
        '"${text.length > 50 ? '${text.substring(0, 50)}...' : text}"',
      );

      final audioBytes = await _azureTts.synthesize(
        text,
        ssmlLang: ssmlLang,
        voiceName: voiceName,
      );
      stopwatch.stop();

      // ── Play the audio ──
      await _playAudioBytes(audioBytes);

      _azureSuccesses++;

      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] Azure playback complete — ${stopwatch.elapsedMilliseconds}ms total',
      );
      return true;
    } on AzureTtsException catch (e) {
      stopwatch.stop();
      _fallbackCount++;

      AppLogger.warn(
        LogCategory.lifecycle,
        '[VOICE] Azure failed (${e.reason.name}) → trying next engine — '
        '${stopwatch.elapsedMilliseconds}ms — ${e.message}',
      );
      return false;
    } catch (e) {
      stopwatch.stop();
      _fallbackCount++;

      AppLogger.warn(
        LogCategory.lifecycle,
        '[VOICE] Azure unexpected error → trying next engine — $e',
      );
      return false;
    }
  }

  // ══════════════════════════════════════════════════════
  //  GOOGLE TTS ENGINE
  // ══════════════════════════════════════════════════════

  Future<bool> _tryGoogleTts(String text, String locale) async {
    final stopwatch = Stopwatch()..start();
    final lang = locale.startsWith('hi') ? 'hi-IN' : 'en-US';
    
    String voice;
    if (isMaleVoice) {
      voice = locale.startsWith('hi') ? 'hi-IN-Neural2-C' : 'en-IN-Neural2-B';
    } else {
      voice = locale.startsWith('hi') ? ApiConfig.googleVoiceName : 'en-US-Neural2-F';
    }

    try {
      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] Using Google TTS voice=$voice lang=$lang',
      );

      final audioBytes = await _googleTts.synthesize(text, languageCode: lang, voiceName: voice);
      stopwatch.stop();

      await _playAudioBytes(audioBytes);
      return true;
    } catch (e) {
      stopwatch.stop();
      _fallbackCount++;
      AppLogger.warn(
        LogCategory.lifecycle,
        '[VOICE] Google TTS failed → trying next engine — ${stopwatch.elapsedMilliseconds}ms — $e',
      );
      return false;
    }
  }

  // ══════════════════════════════════════════════════════
  //  ELEVENLABS ENGINE
  // ══════════════════════════════════════════════════════

  /// Light text cleanup for ElevenLabs — remove emojis, special characters,
  /// and formatting that confuses pronunciation.
  /// ElevenLabs multilingual_v2 handles Hindi/Hinglish natively, so heavy
  /// normalization (SpeechNaturalizer, CaregiverFilter) would hurt pronunciation.
  String _lightCleanForElevenLabs(String text) {
    // Remove emojis (Unicode emoji ranges)
    var clean = text.replaceAll(
      RegExp(
        r'[\u{1F600}-\u{1F64F}]|[\u{1F300}-\u{1F5FF}]|[\u{1F680}-\u{1F6FF}]|'
        r'[\u{1F1E0}-\u{1F1FF}]|[\u{2600}-\u{26FF}]|[\u{2700}-\u{27BF}]|'
        r'[\u{FE00}-\u{FE0F}]|[\u{1F900}-\u{1F9FF}]|[\u{200D}]',
        unicode: true,
      ),
      '',
    );
    // Remove markdown formatting (* _ # `) that confuses TTS
    clean = clean.replaceAll(RegExp(r'[*_#`~]'), '');
    // Remove hashtags
    clean = clean.replaceAll(RegExp(r'#\w+'), '');
    // Remove parenthetical asides like (laughs), (sigh) etc.
    clean = clean.replaceAll(RegExp(r'\([^)]*\)'), '');
    // Remove quotation marks that cause pauses
    clean = clean.replaceAll(RegExp(r'["""\u201C\u201D]'), '');
    // Replace ellipsis with clean pause
    clean = clean.replaceAll('...', ', ');
    clean = clean.replaceAll('…', ', ');
    // Expand medical/common abbreviations so TTS pronounces every word crisply
    clean = clean.replaceAllMapped(
      RegExp(r'(\d+)\s*/\s*(\d+)'),
      (m) => '${m.group(1)} over ${m.group(2)}',
    );
    clean = clean.replaceAllMapped(
      RegExp(r'(\d+)\s*%'),
      (m) => '${m.group(1)} percent',
    );
    clean = clean.replaceAllMapped(
      RegExp(r'₹\s*(\d+(?:\.\d+)?)'),
      (m) => '${m.group(1)} rupees',
    );
    clean = clean.replaceAllMapped(
      RegExp(r'\bRs\.?\s*(\d+(?:\.\d+)?)', caseSensitive: false),
      (m) => '${m.group(1)} rupees',
    );
    clean = clean.replaceAllMapped(
      RegExp(r'(\d+(?:\.\d+)?)\s*°\s*C\b', caseSensitive: false),
      (m) => '${m.group(1)} degrees Celsius',
    );
    clean = clean.replaceAllMapped(
      RegExp(r'(\d+(?:\.\d+)?)\s*°\s*F\b', caseSensitive: false),
      (m) => '${m.group(1)} degrees Fahrenheit',
    );
    clean = clean.replaceAll(RegExp(r'\bDr\.\s*', caseSensitive: false), 'Doctor ');
    clean = clean.replaceAll(RegExp(r'\bTab\.\s*', caseSensitive: false), 'Tablet ');
    clean = clean.replaceAll(RegExp(r'\bCap\.\s*', caseSensitive: false), 'Capsule ');
    clean = clean.replaceAll(RegExp(r'\bBP\b'), 'Blood Pressure');
    clean = clean.replaceAll(RegExp(r'\bHR\b'), 'Heart Rate');
    clean = clean.replaceAll(RegExp(r'\bSpO2\b', caseSensitive: false), 'oxygen level');
    clean = clean.replaceAll(RegExp(r'\bbpm\b', caseSensitive: false), 'beats per minute');
    clean = clean.replaceAll(RegExp(r'\bmg/dL\b', caseSensitive: false), 'milligrams per deciliter');
    clean = clean.replaceAll(RegExp(r'\bSOS\b'), 'S O S');
    clean = clean.replaceAll(RegExp(r'\bOTP\b'), 'O T P');
    clean = clean.replaceAll(RegExp(r'(\d+)\s*mg\b', caseSensitive: false), r'$1 milligrams');
    clean = clean.replaceAll(RegExp(r'(\d+)\s*ml\b', caseSensitive: false), r'$1 milliliters');
    clean = clean.replaceAll(RegExp(r'(\d+)\s*hrs?\b', caseSensitive: false), r'$1 hours');
    clean = clean.replaceAll(RegExp(r'(\d+)\s*mins?\b', caseSensitive: false), r'$1 minutes');
    // Ensure clean breathing space after Hindi purna viram and punctuation
    clean = clean.replaceAll(RegExp(r'([।,.!?])([^\s])'), r'$1 $2');
    // Collapse multiple spaces
    clean = clean.replaceAll(RegExp(r'\s+'), ' ').trim();
    return clean;
  }

  /// Attempt to synthesize and play via ElevenLabs.
  /// Returns true on success, false on any failure (triggering fallback).
  Future<bool> _tryElevenLabs(
    String text,
    int epoch, {
    EmotionTag emotion = EmotionTag.neutral,
    VoidCallback? onPlaybackStarted,
  }) async {
    final stopwatch = Stopwatch()..start();

    try {
      final clean = _lightCleanForElevenLabs(text);
      if (clean.isEmpty) return false;

      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] Using ElevenLabs male=$isMaleVoice emotion=${emotion.name} — '
        '"${clean.length > 50 ? '${clean.substring(0, 50)}...' : clean}"',
      );

      if (ApiConfig.isElevenLabsProxy) {
        final directUrl = await _elevenLabs.synthesizeDirectUrl(
          clean,
          isMale: isMaleVoice,
          emotion: emotion,
        );
        stopwatch.stop();
        if (_disposed || epoch != _speechEpoch) return false;
        if (directUrl == null || directUrl.isEmpty) return false;

        await _playAudioUrl(directUrl, onPlaybackStarted: onPlaybackStarted);
      } else {
        final audioBytes = await _elevenLabs.synthesize(
          clean,
          isMale: isMaleVoice,
          emotion: emotion,
        );
        stopwatch.stop();
        if (_disposed || epoch != _speechEpoch) return false;

        // ── Play the audio ──
        await _playAudioBytes(audioBytes, onPlaybackStarted: onPlaybackStarted);
      }

      _elevenLabsSuccesses++;

      AppLogger.info(
        LogCategory.lifecycle,
        '[VEDA_TRACE] 6. TTS_SPEAK    | engine=ElevenLabs | synth_ms=${stopwatch.elapsedMilliseconds}',
      );
      return true;
    } on ElevenLabsException catch (e) {
      stopwatch.stop();
      _fallbackCount++;

      // A bad key / exhausted quota won't fix itself this session.
      if (e.reason == ElevenLabsFailReason.invalidApiKey ||
          e.reason == ElevenLabsFailReason.quotaExceeded ||
          e.reason == ElevenLabsFailReason.notConfigured) {
        _elevenLabsBlocked = true;
      }

      AppLogger.warn(
        LogCategory.lifecycle,
        '[VOICE] ElevenLabs failed (${e.reason.name}) → fallback to next engine — '
        '${stopwatch.elapsedMilliseconds}ms — ${e.message}',
      );
      return false;
    } catch (e) {
      stopwatch.stop();
      _fallbackCount++;

      AppLogger.warn(
        LogCategory.lifecycle,
        '[VOICE] ElevenLabs unexpected error → fallback to next engine — $e',
      );
      return false;
    }
  }

  // ══════════════════════════════════════════════════════
  //  AUDIO PLAYBACK
  // ══════════════════════════════════════════════════════

  /// Stream MP3 audio directly from a URL via just_audio (no download/disk delay).
  Future<void> _playAudioUrl(
    String url, {
    VoidCallback? onPlaybackStarted,
  }) async {
    try {
      await _audioPlayer.setUrl(url);
      // Natural 1.0 pitch & 1.0 speed prevents any vocal strain or time-stretch artifacts
      try {
        await _audioPlayer.setPitch(1.0);
        await _audioPlayer.setSpeed(1.0);
      } catch (_) {}
      onPlaybackStarted?.call();
      await _audioPlayer.play();
    } catch (e) {
      AppLogger.error(
        LogCategory.lifecycle,
        '[VOICE] Audio URL playback failed: $e',
      );
      rethrow;
    }
  }

  /// Play raw MP3 bytes via just_audio — low-latency, immediate start.
  Future<void> _playAudioBytes(
    Uint8List bytes, {
    VoidCallback? onPlaybackStarted,
  }) async {
    try {
      // Resolve a writable directory — `/tmp` does not exist on Android and
      // silently broke playback when the temp-dir lookup failed at startup.
      String dirPath = _tempDir ?? '';
      if (dirPath.isEmpty) {
        try {
          dirPath = (await getTemporaryDirectory()).path;
        } catch (_) {
          dirPath = Directory.systemTemp.path;
        }
      }

      // Write to temp file (just_audio needs a file/URL source)
      final tempFile = File(
        '$dirPath/eldercare_tts_${DateTime.now().microsecondsSinceEpoch}.mp3',
      );
      await tempFile.writeAsBytes(bytes, flush: true);

      await _audioPlayer.setFilePath(tempFile.path);
      // Play at natural 1.0 pitch & 1.0 speed so there is zero vocal strain
      try {
        await _audioPlayer.setPitch(1.0);
        await _audioPlayer.setSpeed(1.0);
      } catch (_) {}

      // play() blocks until playback completes naturally
      onPlaybackStarted?.call();
      await _audioPlayer.play();

      // Async cleanup — don't block
      tempFile.delete().catchError((_) => tempFile);
    } catch (e) {
      AppLogger.error(
        LogCategory.lifecycle,
        '[VOICE] Audio playback failed: $e',
      );
      rethrow;
    }
  }

  // ══════════════════════════════════════════════════════
  //  FLUTTER_TTS FALLBACK (DISABLED — kept for re-enable)
  // ══════════════════════════════════════════════════════

  /// Fallback: speak via flutter_tts (plain mode).
  // ignore: unused_element
  Future<void> _fallbackToFlutterTts(String text, String locale) async {
    AppLogger.info(
      LogCategory.lifecycle,
      '[VOICE] Fallback → flutter_tts (locale=$locale)',
    );

    try {
      await _tts.speakInLanguage(text, locale);
      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] Fallback success — flutter_tts completed',
      );
    } catch (e) {
      AppLogger.error(
        LogCategory.lifecycle,
        '[VOICE] flutter_tts fallback also failed: $e',
      );
    }
  }

  /// Fallback: speak via flutter_tts with emotion modulation.
  // ignore: unused_element
  Future<void> _fallbackToFlutterTtsWithEmotion(
    String text,
    String locale,
    EmotionTag emotion,
  ) async {
    AppLogger.info(
      LogCategory.lifecycle,
      '[VOICE] Fallback → flutter_tts with emotion=${emotion.name} (locale=$locale)',
    );

    try {
      await _tts.speakWithEmotion(text, locale, emotion);
      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] Fallback success — flutter_tts completed',
      );
    } catch (e) {
      AppLogger.error(
        LogCategory.lifecycle,
        '[VOICE] flutter_tts fallback also failed: $e',
      );
    }
  }

  // ══════════════════════════════════════════════════════
  //  STOP & CLEANUP
  // ══════════════════════════════════════════════════════

  /// Stop ALL audio — Edge TTS/ElevenLabs (just_audio) and flutter_tts.
  Future<void> stop() async {
    _speechEpoch++;
    _isSpeaking = false;

    // Stop just_audio player (used by Edge TTS + ElevenLabs)
    try {
      await _audioPlayer.stop();
    } catch (_) {}

    // Stop flutter_tts
    try {
      await _tts.stop();
    } catch (_) {}
  }

  /// Clean up all resources.
  Future<void> dispose() async {
    _disposed = true;
    await stop();
    await _audioPlayer.dispose();
    _tts.dispose();
    _azureTts.clearCache();
    _edgeTts.clearCache();
    _googleTts.clearCache();
    _elevenLabs.clearCache();

    AppLogger.info(
      LogCategory.lifecycle,
      '[VOICE] VoiceEngine disposed — '
      'total=$_totalCalls, azure=$_azureSuccesses, '
      'elevenLabs=$_elevenLabsSuccesses, fallback=$_fallbackCount',
    );
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../services/app_logger.dart';
import 'emotion_tagger.dart';
import 'tts_text_cleaner.dart';

/// Reason for Edge TTS failure — used for precise fallback logging.
enum EdgeTtsFailReason {
  networkError,
  timeout,
  emptyResponse,
  serverError,
  unknown,
}

/// Exception thrown when Edge TTS fails.
class EdgeTtsException implements Exception {
  final EdgeTtsFailReason reason;
  final String message;

  const EdgeTtsException(this.reason, this.message);

  @override
  String toString() => 'EdgeTtsException(${reason.name}): $message';
}

/// Edge TTS client — calls backend which uses edge-tts Python library.
///
/// The Python library handles Sec-MS-GEC token generation (required since Oct 2024).
/// Same neural voices as Azure (hi-IN-SwaraNeural, en-IN-NeerjaNeural).
/// FREE — no API key needed.
class EdgeTtsService {
  EdgeTtsService._();
  static final EdgeTtsService instance = EdgeTtsService._();

  /// Persistent HTTP client to reuse TLS connection to Render backend.
  static final http.Client _httpClient = http.Client();

  /// Timeout for API requests.
  static const _requestTimeout = Duration(seconds: 12);

  /// LRU cache: text+voice+prosody hash → MP3 bytes.
  final Map<String, Uint8List> _audioCache = {};
  static const int _maxCacheEntries = 24;

  /// Edge TTS is always configured (backend handles auth).
  bool get isConfigured => true;

  /// Map [EmotionTag] to expressive prosody (`rate` and `pitch`) so the
  /// neural voice shifts warmth, energy, and urgency like a human assistant.
  static ({String rate, String pitch}) prosodyForEmotion(EmotionTag emotion) {
    switch (emotion) {
      case EmotionTag.reassurance:
        return (rate: '-4%', pitch: '+4Hz');
      case EmotionTag.warning:
        return (rate: '-2%', pitch: '-1Hz');
      case EmotionTag.urgent:
        return (rate: '+6%', pitch: '+3Hz');
      case EmotionTag.neutral:
        return (rate: '+2%', pitch: '+2Hz');
    }
  }

  /// Pre-warm TCP/TLS connection to the backend TTS endpoint.
  Future<void> warmUp() async {
    try {
      await _httpClient
          .head(Uri.parse('${ApiConfig.baseUrl}/tts/voices'))
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  // ══════════════════════════════════════════════════════
  //  SYNTHESIZE
  // ══════════════════════════════════════════════════════

  /// Synthesize text to MP3 audio bytes via backend Edge TTS endpoint.
  ///
  /// Backend uses edge-tts Python library which handles Sec-MS-GEC token.
  /// Returns raw MP3 [Uint8List] on success.
  /// Throws [EdgeTtsException] on failure.
  Future<Uint8List> synthesize(
    String text, {
    String? voiceName,
    EmotionTag emotion = EmotionTag.neutral,
    String? rate,
    String? pitch,
    String volume = '+0%',
  }) async {
    if (text.trim().isEmpty) {
      throw const EdgeTtsException(
        EdgeTtsFailReason.emptyResponse,
        'Empty text provided',
      );
    }

    final voice = voiceName ?? 'hi-IN-SwaraNeural';
    final prosody = prosodyForEmotion(emotion);
    final resolvedRate = rate ?? prosody.rate;
    final resolvedPitch = pitch ?? prosody.pitch;

    // ── Check cache ──
    final cacheKey = '${text.trim().toLowerCase()}_${voice}_${resolvedRate}_$resolvedPitch';
    if (_audioCache.containsKey(cacheKey)) {
      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] Edge TTS cache hit',
      );
      return _audioCache[cacheKey]!;
    }

    // ── Clean text ──
    final cleanedSentences = TtsTextCleaner.cleanForAzure(text);
    if (cleanedSentences.isEmpty) {
      throw const EdgeTtsException(
        EdgeTtsFailReason.emptyResponse,
        'Text cleaned to empty',
      );
    }
    final cleanedText = cleanedSentences.join(' ');

    // ── Call backend ──
    final stopwatch = Stopwatch()..start();

    try {
      final response = await _httpClient
          .post(
            Uri.parse('${ApiConfig.baseUrl}/tts/synthesize'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'text': cleanedText,
              'voice': voice,
              'rate': resolvedRate,
              'pitch': resolvedPitch,
            }),
          )
          .timeout(_requestTimeout);

      stopwatch.stop();
      final elapsed = stopwatch.elapsedMilliseconds;

      if (response.statusCode == 200) {
        final bytes = response.bodyBytes;
        if (bytes.isEmpty || bytes.length < 100) {
          throw const EdgeTtsException(
            EdgeTtsFailReason.emptyResponse,
            'Backend returned empty/tiny audio',
          );
        }

        _addToCache(cacheKey, bytes);

        AppLogger.info(
          LogCategory.lifecycle,
          '[VOICE] Edge TTS success — voice=$voice, '
          '${bytes.length} bytes, ${elapsed}ms',
        );
        return bytes;
      } else {
        throw EdgeTtsException(
          EdgeTtsFailReason.serverError,
          'HTTP ${response.statusCode}: ${response.body.length > 150 ? response.body.substring(0, 150) : response.body}',
        );
      }
    } on TimeoutException {
      stopwatch.stop();
      throw EdgeTtsException(
        EdgeTtsFailReason.timeout,
        'Request timed out after ${_requestTimeout.inSeconds}s',
      );
    } on EdgeTtsException {
      rethrow;
    } catch (e) {
      stopwatch.stop();
      throw EdgeTtsException(
        EdgeTtsFailReason.networkError,
        'Network error: $e',
      );
    }
  }

  // ══════════════════════════════════════════════════════
  //  CACHE
  // ══════════════════════════════════════════════════════

  void _addToCache(String key, Uint8List bytes) {
    if (_audioCache.length >= _maxCacheEntries) {
      _audioCache.remove(_audioCache.keys.first);
    }
    _audioCache[key] = bytes;
  }

  void clearCache() => _audioCache.clear();
}

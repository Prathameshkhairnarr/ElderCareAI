import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../services/app_logger.dart';
import 'emotion_tagger.dart';

/// Reason for ElevenLabs failure — used for precise fallback logging.
enum ElevenLabsFailReason {
  notConfigured,
  quotaExceeded,
  rateLimited,
  invalidApiKey,
  networkError,
  timeout,
  emptyResponse,
  serverError,
  unknown,
}

/// Exception thrown when ElevenLabs TTS fails.
class ElevenLabsException implements Exception {
  final ElevenLabsFailReason reason;
  final String message;

  const ElevenLabsException(this.reason, this.message);

  @override
  String toString() => 'ElevenLabsException(${reason.name}): $message';
}

/// ElevenLabs Text-to-Speech API client.
///
/// Features:
///   - 6-second timeout guard
///   - In-memory LRU cache for repeated phrases (last 20)
///   - Typed exceptions for precise fallback decisions
///   - Elder-care optimized voice settings (stable, warm)
///   - Fully async — never blocks UI
class ElevenLabsService {
  ElevenLabsService._();
  static final ElevenLabsService instance = ElevenLabsService._();

  /// Persistent HTTP client to reuse TLS connection across TTS calls.
  static final http.Client _httpClient = http.Client();

  /// Timeout for API requests — generous for elevenlabsofficial.com queue.
  static const _requestTimeout = Duration(seconds: 25);

  /// LRU cache: text+voice+emotion hash → MP3 bytes.
  final Map<String, Uint8List> _audioCache = {};
  /// LRU cache: text+voice+emotion hash → direct audio URL (for proxy streaming).
  final Map<String, String> _urlCache = {};
  static const int _maxCacheEntries = 20;

  /// Whether ElevenLabs is configured with a real API key.
  bool get isConfigured => ApiConfig.isElevenLabsEnabled;

  /// Pre-warm TLS connection to ElevenLabs endpoint.
  Future<void> warmUp() async {
    if (!isConfigured) return;
    try {
      await _httpClient
          .head(Uri.parse(ApiConfig.elevenLabsBaseUrl))
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  /// Map [EmotionTag] to expressive ElevenLabs voice settings.
  static Map<String, dynamic> voiceSettingsForEmotion(EmotionTag emotion) {
    switch (emotion) {
      case EmotionTag.reassurance:
        return {
          'stability': 0.40,
          'similarity_boost': 0.84,
          'style': 0.58,
          'use_speaker_boost': true,
        };
      case EmotionTag.warning:
        return {
          'stability': 0.56,
          'similarity_boost': 0.85,
          'style': 0.40,
          'use_speaker_boost': true,
        };
      case EmotionTag.urgent:
        return {
          'stability': 0.52,
          'similarity_boost': 0.85,
          'style': 0.55,
          'use_speaker_boost': true,
        };
      case EmotionTag.neutral:
        return {
          'stability': 0.46,
          'similarity_boost': 0.84,
          'style': 0.45,
          'use_speaker_boost': true,
        };
    }
  }

  /// Synthesize text via elevenlabsofficial.com proxy and return the direct MP3 URL
  /// for immediate streaming without waiting for full file download + disk write.
  /// Returns null if not using the proxy (caller should use [synthesize]).
  Future<String?> synthesizeDirectUrl(
    String text, {
    bool isMale = false,
    EmotionTag emotion = EmotionTag.neutral,
  }) async {
    if (!isConfigured) {
      throw const ElevenLabsException(
        ElevenLabsFailReason.notConfigured,
        'ElevenLabs API key not configured',
      );
    }
    if (!ApiConfig.isElevenLabsProxy) return null;
    if (text.trim().isEmpty) {
      throw const ElevenLabsException(
        ElevenLabsFailReason.emptyResponse,
        'Empty text provided',
      );
    }

    final cacheKey = '${isMale ? 'm' : 'f'}_${emotion.name}_${text.trim().toLowerCase()}';
    if (_urlCache.containsKey(cacheKey)) {
      AppLogger.info(LogCategory.lifecycle, '[VOICE] ElevenLabs URL cache hit');
      return _urlCache[cacheKey];
    }

    final voiceId = isMale
        ? ApiConfig.elevenLabsMaleVoiceId
        : ApiConfig.elevenLabsFemaleVoiceId;

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ${ApiConfig.elevenLabsApiKey}',
      'Accept': 'application/json',
    };
    final payload = jsonEncode({
      'text': text,
      'model_id': ApiConfig.elevenLabsModel,
      'voice_id': voiceId,
      'voice_settings': voiceSettingsForEmotion(emotion),
    });

    for (int attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await _httpClient
            .post(
              Uri.parse(ApiConfig.elevenLabsEndpoint(isMale)),
              headers: headers,
              body: payload,
            )
            .timeout(_requestTimeout);

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final directUrl =
              (data['direct_url'] ?? data['audio_url'] ?? data['url'])
                  as String?;
          if (directUrl == null || directUrl.isEmpty) {
            throw const ElevenLabsException(
              ElevenLabsFailReason.emptyResponse,
              'Proxy returned no direct_url for audio',
            );
          }
          if (_urlCache.length >= _maxCacheEntries) {
            _urlCache.remove(_urlCache.keys.first);
          }
          _urlCache[cacheKey] = directUrl;
          return directUrl;
        } else if (response.statusCode == 429 && attempt == 0) {
          await Future.delayed(const Duration(milliseconds: 1200));
          continue;
        } else if (response.statusCode == 429) {
          throw const ElevenLabsException(
            ElevenLabsFailReason.rateLimited,
            'Rate limited (429)',
          );
        } else if (response.statusCode == 402) {
          throw const ElevenLabsException(
            ElevenLabsFailReason.quotaExceeded,
            'Quota exceeded (402)',
          );
        } else if (response.statusCode == 401) {
          throw const ElevenLabsException(
            ElevenLabsFailReason.invalidApiKey,
            'Invalid API key (401)',
          );
        } else {
          throw ElevenLabsException(
            ElevenLabsFailReason.serverError,
            'HTTP ${response.statusCode}',
          );
        }
      } on TimeoutException {
        throw ElevenLabsException(
          ElevenLabsFailReason.timeout,
          'Request timed out after ${_requestTimeout.inSeconds}s',
        );
      } on ElevenLabsException {
        rethrow;
      } catch (e) {
        throw ElevenLabsException(
          ElevenLabsFailReason.networkError,
          'Network error: $e',
        );
      }
    }
    throw const ElevenLabsException(
      ElevenLabsFailReason.rateLimited,
      'Rate limited (429)',
    );
  }

  /// Synthesize text to MP3 audio bytes via ElevenLabs API.
  ///
  /// Returns raw MP3 [Uint8List] on success.
  /// Throws [ElevenLabsException] with a typed [ElevenLabsFailReason] on failure.
  Future<Uint8List> synthesize(
    String text, {
    bool isMale = false,
    EmotionTag emotion = EmotionTag.neutral,
  }) async {
    if (!isConfigured) {
      throw const ElevenLabsException(
        ElevenLabsFailReason.notConfigured,
        'ElevenLabs API key not configured',
      );
    }

    if (text.trim().isEmpty) {
      throw const ElevenLabsException(
        ElevenLabsFailReason.emptyResponse,
        'Empty text provided',
      );
    }

    // ── Check cache ──
    final cacheKey = '${isMale ? 'm' : 'f'}_${emotion.name}_${text.trim().toLowerCase()}';
    if (_audioCache.containsKey(cacheKey)) {
      AppLogger.info(
        LogCategory.lifecycle,
        '[VOICE] ElevenLabs cache hit (${cacheKey.length} chars)',
      );
      return _audioCache[cacheKey]!;
    }

    // ── API call with timeout ──
    final stopwatch = Stopwatch()..start();
    final voiceId = isMale
        ? ApiConfig.elevenLabsMaleVoiceId
        : ApiConfig.elevenLabsFemaleVoiceId;
    final useProxy = ApiConfig.isElevenLabsProxy;

    try {
      final headers = <String, String>{
        'Content-Type': 'application/json',
        if (useProxy) ...{
          'Authorization': 'Bearer ${ApiConfig.elevenLabsApiKey}',
          'Accept': 'application/json',
        } else ...{
          'xi-api-key': ApiConfig.elevenLabsApiKey,
          'Accept': 'audio/mpeg',
        },
      };

      final payload = <String, dynamic>{
        'text': text,
        'model_id': ApiConfig.elevenLabsModel,
        if (useProxy) 'voice_id': voiceId,
        'voice_settings': voiceSettingsForEmotion(emotion),
      };

      final response = await _httpClient
          .post(
            Uri.parse(ApiConfig.elevenLabsEndpoint(isMale)),
            headers: headers,
            body: jsonEncode(payload),
          )
          .timeout(_requestTimeout);

      stopwatch.stop();
      final elapsed = stopwatch.elapsedMilliseconds;

      // ── Handle HTTP status codes ──
      switch (response.statusCode) {
        case 200:
          Uint8List bytes;
          if (useProxy) {
            final data = jsonDecode(response.body) as Map<String, dynamic>;
            final directUrl =
                (data['direct_url'] ?? data['audio_url'] ?? data['url'])
                    as String?;
            if (directUrl == null || directUrl.isEmpty) {
              throw const ElevenLabsException(
                ElevenLabsFailReason.emptyResponse,
                'Proxy returned no direct_url for audio',
              );
            }
            final audioResponse = await http
                .get(Uri.parse(directUrl))
                .timeout(_requestTimeout);
            if (audioResponse.statusCode != 200) {
              throw ElevenLabsException(
                ElevenLabsFailReason.serverError,
                'Failed to download audio from direct_url (HTTP ${audioResponse.statusCode})',
              );
            }
            bytes = audioResponse.bodyBytes;
          } else {
            bytes = response.bodyBytes;
          }

          if (bytes.isEmpty) {
            throw const ElevenLabsException(
              ElevenLabsFailReason.emptyResponse,
              'API returned empty audio',
            );
          }

          // Cache the result
          _addToCache(cacheKey, bytes);

          AppLogger.info(
            LogCategory.lifecycle,
            '[VOICE] ElevenLabs success — voice=$voiceId, '
            '${bytes.length} bytes, ${elapsed}ms',
          );
          return bytes;

        case 401:
          throw const ElevenLabsException(
            ElevenLabsFailReason.invalidApiKey,
            'Invalid API key (401)',
          );

        case 402:
          throw const ElevenLabsException(
            ElevenLabsFailReason.quotaExceeded,
            'Quota exceeded (402)',
          );

        case 429:
          throw const ElevenLabsException(
            ElevenLabsFailReason.rateLimited,
            'Rate limited (429)',
          );

        default:
          throw ElevenLabsException(
            ElevenLabsFailReason.serverError,
            'HTTP ${response.statusCode}: ${response.body.length > 200 ? response.body.substring(0, 200) : response.body}',
          );
      }
    } on TimeoutException {
      stopwatch.stop();
      throw ElevenLabsException(
        ElevenLabsFailReason.timeout,
        'Request timed out after ${_requestTimeout.inSeconds}s',
      );
    } on ElevenLabsException {
      rethrow;
    } catch (e) {
      throw ElevenLabsException(
        ElevenLabsFailReason.networkError,
        'Network error: $e',
      );
    }
  }

  /// Add audio bytes to LRU cache, evicting oldest if full.
  void _addToCache(String key, Uint8List bytes) {
    if (_audioCache.length >= _maxCacheEntries) {
      _audioCache.remove(_audioCache.keys.first);
    }
    _audioCache[key] = bytes;
  }

  /// Clear the audio cache.
  void clearCache() {
    _audioCache.clear();
    _urlCache.clear();
  }
}

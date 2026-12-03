import 'dart:convert';
import 'dart:async';
import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../services/app_logger.dart';
import '../services/api_service.dart';
import '../services/health_profile_service.dart';
import '../services/risk_score_provider.dart';
import '../services/system_status_manager.dart';
import '../services/user_memory_service.dart';
import '../services/health_service.dart';
import '../services/free_model_budget.dart';
import 'action_handler.dart';
import 'conversation_memory.dart';
import 'emotion_tagger.dart';
import 'intent_router.dart';
import 'language_detector.dart';
import 'text_normalizer.dart';

/// Response from the AI brain — includes text, emotion tag, and source.
class AiResponse {
  final String text;
  final EmotionTag emotion;
  final String source; // 'freemodel', 'azure_openai', 'gemini', 'system', or 'local'

  const AiResponse({
    required this.text,
    required this.emotion,
    this.source = 'local',
  });
}

/// Hybrid AI Brain — FreeModel Doctor + System Command Handler.
///
/// Pipeline (priority order):
///   1. Check system commands via IntentRouter (SMS, SOS, health, medicine, etc.)
///   2. If no system match → send to FreeModel (gemini-3.7-flash)
///   3. If FreeModel is unavailable → fallback to Gemini
///   4. If Gemini is unavailable → legacy Azure OpenAI / GitHub Models
///   5. If all AI fails → warm fallback from IntentRouter
///
/// Safety: NEVER diagnoses, NEVER prescribes, always defers to doctor.
class AiBrainService {
  AiBrainService._();
  static final AiBrainService instance = AiBrainService._();

  final _memory = ConversationMemory.instance;
  final _localRouter = IntentRouter();
  final _healthService = HealthProfileService();
  final _riskProvider = RiskScoreProvider();

  /// API call timeout — generous for elderly users on slow networks.
  static const _apiTimeout = Duration(seconds: 15);

  /// Concurrency guard — prevent multiple simultaneous AI calls.
  bool _aiCallInProgress = false;

  /// System prompt — Professional Female AI Doctor (Veda).
  ///
  /// Natural Hindi doctor conversation. Short, warm, human-like.
  /// Build a language-locked system prompt so English inputs NEVER receive
  /// Hindi/Devanagari replies, and Hinglish/Hindi inputs receive natural Devanagari.
  String _buildSystemPrompt(DetectedLanguage language) {
    final isEnglish = language == DetectedLanguage.english;
    final langBlock = isEnglish
        ? '══ LANGUAGE RULE (STRICT ENGLISH ONLY) ══\n'
          '• The user is speaking in ENGLISH. You MUST reply ONLY in clear, natural English.\n'
          '• NEVER use Hindi words, Hinglish, or Devanagari script.\n'
        : '══ LANGUAGE RULE (STRICT HINDI / DEVANAGARI) ══\n'
          '• The user is speaking in HINGLISH/HINDI. Reply in natural, caring Hindi written in Devanagari script (e.g. "नमस्ते! यह दवा सिर दर्द और माइग्रेन के लिए है।").\n'
          '• Keep medicine names and common medical terms in English.\n';

    return 'You are Veda — a warm, caring female AI health assistant for Indian users.\n'
        '\n'
        '$langBlock\n'
        '══ FOCUS, EMOTION & CONVERSATION STYLE ══\n'
        '• Answer ONLY based on what the user is talking about RIGHT NOW in their latest message. Never bring up unrelated past symptoms.\n'
        '• Match emotion to the user\'s speech: if they are in pain or discomfort, start with genuine warmth and empathy (e.g. "Oh, I\'m sorry to hear you\'re having such severe acidity..." / "ओह, यह सुनकर बुरा लगा कि आपको इतनी तकलीफ़ हो रही है...").\n'
        '• Speak like a real caring doctor in ONE normal, balanced paragraph (no bullet points, no numbered lists, no markdown).\n'
        '• Mention the likely cause of their problem when helpful (e.g. heavy/spicy food, empty stomach, weather, or infection).\n'
        '• STRICT MEDICINE DATASET RULE: For ANY medicine name, composition, or Indian Rupee price, use ONLY the medicines provided in [DATASET_MEDICINES] from the A-Z Indian Medicines Dataset. NEVER invent, guess, or recall medicine names or prices from your own memory. If [DATASET_MEDICINES] is empty or has no match, give safe home/general care advice without naming unverified medicines.\n'
        '• Always state medicine prices in Indian Rupees (e.g. "104 rupees"), NEVER in USD.\n'
        '• When suggesting a medicine from [DATASET_MEDICINES], frequently (not robotically on every casual turn) remind them to get it prescribed or verified by a doctor.\n'
        '• For severe or red-flag symptoms (chest pain, breathing trouble, fainting, bleeding), advise immediate emergency treatment (hospital or 112).\n'
        '• DIAGNOSTIC FLOW: Follow [DIAGNOSTIC_STAGE] in the user message. On normal turns (1 to 4), keep the reply to 3-4 sentences and end with ONE targeted follow-up question strictly related to their illness (e.g. food eaten, duration, other symptoms). On SUMMARY_TURN (after 4 questions), summarize everything in 5-6 concise lines covering probable cause, dataset medicine with ₹ price, safe care, and doctor advice.\n'
        '\n'
        '══ APP CONTROL (JSON only) ══\n'
        '{"action":"change_theme","value":"dark"}\n'
        '{"action":"send_sos"}\n'
        '{"action":"update_health_profile","field":"weight","value":"72"}\n'
        '{"action":"save_user_name","value":"Rahul"}\n'
        '{"action":"navigate","value":"health_profile"}\n'
        'For conversation: ONLY plain text. NO JSON. NO asterisks.';
  }

  static const String _systemPrompt = '';

  /// Whether any AI backend is configured.
  bool get isAiEnabled =>
      ApiConfig.isFreeModelEnabled ||
      ApiConfig.isAzureOpenAiEnabled ||
      _isGeminiEnabled;

  bool get _isGeminiEnabled => ApiConfig.geminiApiKey.isNotEmpty;

  // ══════════════════════════════════════════════════════
  //  HYBRID RESPONSE ENGINE
  // ══════════════════════════════════════════════════════

  /// Generate a response using the hybrid engine.
  ///
  /// Flow:
  ///   1. System commands (instant, local)
  ///   2. Azure OpenAI eldercare-gpt (primary AI)
  ///   3. Gemini (secondary AI fallback)
  ///   4. Warm conversational fallback
  Future<AiResponse> generateResponse(
    String userInput, {
    DetectedLanguage language = DetectedLanguage.hindi,
  }) async {
    final normalized = TextNormalizer.normalize(userInput);

    AppLogger.info(
      LogCategory.lifecycle,
      '[AI] ═══ NEW REQUEST ═══ Input: "$userInput"',
    );
    AppLogger.info(
      LogCategory.lifecycle,
      '[AI] 🤖 Agent Identity: AIdoctorVeda-Vicky\n'
      '[AI] 🧠 Brain: ${ApiConfig.isFreeModelEnabled ? "${ApiConfig.freeModelModel} (single model, FreeModel)" : "❌ MISSING"}\n'
      '[AI] 📊 Quota: ${FreeModelBudget.instance.usedTokens} used / '
      '${ApiConfig.freeModelMonthlySoftLimit} monthly soft cap, '
      '${FreeModelBudget.instance.remainingTokens} left\n'
      '[AI] Engines: FreeModel=${ApiConfig.isFreeModelEnabled ? "ON" : "OFF"} | '
      'Gemini ${ApiConfig.geminiModel}=${_isGeminiEnabled ? "ON" : "OFF"} | '
      'Legacy Azure/GitHub=${ApiConfig.isAzureOpenAiEnabled ? "ON" : "OFF"}',
    );

    // ── Step 1: System commands first (instant) ──
    final systemResponse = await _trySystemCommand(userInput, language);
    if (systemResponse != null) return systemResponse;

    // ── Concurrency guard ──
    if (_aiCallInProgress) {
      AppLogger.warn(
        LogCategory.lifecycle,
        '[AI] AI call already in progress — using warm fallback',
      );
      return await _warmFallback(userInput, language);
    }

    _aiCallInProgress = true;
    final stopwatch = Stopwatch()..start();

    try {
      // ── Step 2: FreeModel (primary brain) ──
      if (ApiConfig.isFreeModelEnabled) {
        final isSummaryTurn = _diagnosticTurn >= 4;
        final aiText = await _callFreeModel(
          userInput,
          language,
        ).timeout(_apiTimeout);

        if (aiText != null && aiText.isNotEmpty) {
          final maxSentences = isSummaryTurn ? 6 : 4;
          final limited = _limitSentences(_toNaturalParagraph(aiText), maxSentences);
          final safe = isSummaryTurn
              ? limited
              : _ensureReturnQuestion(limited, userInput, language);
          final emotion = EmotionTagger.tag(safe);
          _memory.addTurn(userInput, safe);
          _advanceDiagnosticTurn(userInput);

          stopwatch.stop();
          AppLogger.info(
            LogCategory.lifecycle,
            '[VEDA_TRACE] 5. AI_BRAIN     | model=${ApiConfig.freeModelModel} | ms=${stopwatch.elapsedMilliseconds} | summary=$isSummaryTurn',
          );

          return AiResponse(
            text: safe,
            emotion: emotion,
            source: 'freemodel',
          );
        }
      }

      // ── Step 3: Fallback to Gemini (secondary) ──
      if (_isGeminiEnabled) {
        final aiText = await _callGemini(
          userInput,
          normalized,
          language,
        ).timeout(_apiTimeout);

        if (aiText != null && aiText.isNotEmpty) {
          final safe = _ensureReturnQuestion(
            _limitSentences(_toNaturalParagraph(aiText), 3),
            userInput,
            language,
          );
          final emotion = EmotionTagger.tag(safe);
          _memory.addTurn(userInput, safe);

          stopwatch.stop();
          AppLogger.info(
            LogCategory.lifecycle,
            '[AI] ✅ USING: Gemini (${ApiConfig.geminiModel}) — ${stopwatch.elapsedMilliseconds}ms',
          );
          AppLogger.info(
            LogCategory.lifecycle,
            '[AI] Response: "${safe.length > 80 ? '${safe.substring(0, 80)}...' : safe}"',
          );

          return AiResponse(text: safe, emotion: emotion, source: 'gemini');
        }
      }

      // ── Step 4: Legacy Azure OpenAI / GitHub Models (last resort) ──
      if (ApiConfig.isAzureOpenAiEnabled) {
        final aiText = await _callAzureOpenAi(
          userInput,
          language,
        ).timeout(_apiTimeout);

        if (aiText != null && aiText.isNotEmpty) {
          final safe = _ensureReturnQuestion(
            _limitSentences(_toNaturalParagraph(aiText), 3),
            userInput,
            language,
          );
          final emotion = EmotionTagger.tag(safe);
          _memory.addTurn(userInput, safe);

          stopwatch.stop();
          AppLogger.info(
            LogCategory.lifecycle,
            '[AI] ✅ USING: Azure OpenAI (gpt-4o) — ${stopwatch.elapsedMilliseconds}ms',
          );
          AppLogger.info(
            LogCategory.lifecycle,
            '[AI] Response: "${safe.length > 80 ? '${safe.substring(0, 80)}...' : safe}"',
          );

          return AiResponse(
            text: safe,
            emotion: emotion,
            source: 'azure_openai',
          );
        }
      }
    } on TimeoutException {
      stopwatch.stop();
      AppLogger.warn(
        LogCategory.lifecycle,
        '[AI] AI timeout (${stopwatch.elapsedMilliseconds}ms) → warm fallback',
      );
    } catch (e) {
      stopwatch.stop();
      AppLogger.warn(
        LogCategory.lifecycle,
        '[AI] AI error (${stopwatch.elapsedMilliseconds}ms): $e → warm fallback',
      );
    } finally {
      _aiCallInProgress = false;
    }

    // ── Step 4: Warm conversational fallback ──
    return await _warmFallback(userInput, language);
  }

  // ══════════════════════════════════════════════════════
  //  SYSTEM COMMAND HANDLER
  // ══════════════════════════════════════════════════════

  Future<AiResponse?> _trySystemCommand(
    String input,
    DetectedLanguage language,
  ) async {
    final rawText = input.toLowerCase().trim();
    final normalized = TextNormalizer.normalize(input);

    if (!_looksLikeSystemQuery(rawText, normalized)) return null;

    final responseText = await _localRouter.getResponse(
      input,
      language: language,
    );

    if (_isWarmFallback(responseText)) return null;

    final emotion = EmotionTagger.tag(responseText);
    _memory.addTurn(input, responseText);

    AppLogger.info(
      LogCategory.lifecycle,
      '[AI] System command: "${responseText.length > 60 ? '${responseText.substring(0, 60)}...' : responseText}"',
    );

    return AiResponse(text: responseText, emotion: emotion, source: 'system');
  }

  bool _looksLikeSystemQuery(String rawText, String normalized) {
    // Only treat pure 1-2 word greetings/thanks as instant system replies;
    // longer messages like "Hello, I have acidity..." must go to the AI brain.
    final words = rawText.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length <= 2) {
      const standaloneGreetings = {
        'namaste',
        'namaskar',
        'hello',
        'hi',
        'hey',
        'shukriya',
        'dhanyawad',
        'thanks',
      };
      if (words.any(standaloneGreetings.contains)) return true;
    }

    const systemKeywords = {
      'health score',
      'health status',
      'bmi',
      'suraksha',
      'scan sms',
      'check message',
      'sos',
      'emergency',
      'ambulance',
      'bachao',
      'medicine time',
      'reminder check',
      'system status',
      'chal raha',
      'console',
    };

    for (final keyword in systemKeywords) {
      if (rawText.contains(keyword) || normalized.contains(keyword)) {
        return true;
      }
    }
    return false;
  }

  bool _isWarmFallback(String response) {
    const fallbackMarkers = [
      'tabiyat ke baare',
      'guidance de sakti',
      'symptoms ke baare',
      'health concern',
      'kya karna chahiye',
      'describe it',
      'what to do',
      'guide karungi',
      'pain or discomfort',
      'bothering you',
    ];

    final lower = response.toLowerCase();
    for (final marker in fallbackMarkers) {
      if (lower.contains(marker)) return true;
    }
    return false;
  }

  // ══════════════════════════════════════════════════════
  //  FREEMODEL (PRIMARY AI)
  // ══════════════════════════════════════════════════════

  /// Call the FreeModel OpenAI-compatible chat endpoint.
  ///
  /// Uses exactly ONE model ([ApiConfig.freeModelModel]) — never a different
  /// provider — so the shared 1M/month quota stays predictable.
  ///
  /// Token savings applied here:
  ///   • pre-flight check against [FreeModelBudget],
  ///   • only the last few history turns, one-lined and clipped,
  ///   • [ApiConfig.freeModelMaxOutputTokens] cap on generated tokens.
  ///
  /// Tracks diagnostic Q&A turns (1..4 = ask 1 illness-related question, 4+ = 5-6 line summary).
  int _diagnosticTurn = 0;

  String _diagnosticStageTag() {
    if (_diagnosticTurn >= 4) {
      return '[DIAGNOSTIC_STAGE] SUMMARY_TURN (after 4 questions): Summarize the user\'s issue in 5-6 concise lines with probable cause, A-Z dataset medicine + ₹ price (if any), safe care, and doctor prescription advice.';
    }
    final nextTurn = _diagnosticTurn + 1;
    return '[DIAGNOSTIC_STAGE] QUESTION_TURN ($nextTurn/4): Show empathy, guess likely cause, give dataset medicine if relevant, and ask ONE specific follow-up question about their illness.';
  }

  void _advanceDiagnosticTurn(String userInput) {
    final lower = userInput.toLowerCase();
    const goodbyeWords = ['bye', 'goodbye', 'good night', 'shukriya', 'dhanyawad', 'thank you', 'thanks'];
    if (_diagnosticTurn >= 4 || goodbyeWords.any(lower.contains)) {
      _diagnosticTurn = 0;
    } else {
      _diagnosticTurn++;
    }
  }

  /// Persistent HTTP client to reuse TLS connections across turns.
  static final http.Client _httpClient = http.Client();

  /// Cached user medications so `_buildContext` doesn't hit the network every turn.
  static List<String>? _cachedUserMeds;
  static DateTime? _cachedUserMedsAt;

  /// Cached vitals string so `_buildContext` doesn't re-query 5 health metrics every turn.
  static String? _cachedVitals;
  static DateTime? _cachedVitalsAt;

  /// Returns null on budget exhaustion or failure so the caller drops to
  /// direct Gemini (separate quota).
  Future<String?> _callFreeModel(
    String rawInput,
    DetectedLanguage language,
  ) async {
    if (!await FreeModelBudget.instance.canSpend()) return null;

    // Run context & medicine dataset lookup in parallel to save 1-2s per turn.
    final results = await Future.wait<String>([
      _buildContext(language),
      _lookupDatasetMedicines(rawInput),
    ]);
    final context = results[0];
    final medContext = results[1];
    final history = _memory.getFormattedHistory(
      limitTurns: ApiConfig.freeModelHistoryTurns,
      maxLineChars: ApiConfig.freeModelHistoryLineChars,
    );

    final isSummaryTurn = _diagnosticTurn >= 4;
    final stageTag = _diagnosticStageTag();
    AppLogger.info(
      LogCategory.lifecycle,
      '[VEDA_TRACE] 3. DIAGNOSTIC   | turn=${_diagnosticTurn + 1}/4 | summary=$isSummaryTurn',
    );

    final langRule = language == DetectedLanguage.english
        ? '[REPLY_LANG] User spoke in ENGLISH. Reply ONLY in clear English (zero Hindi words).'
        : '[REPLY_LANG] User spoke in HINGLISH/HINDI. Reply in natural Hindi using Devanagari script (keep medicine names in English).';

    final userMessage = StringBuffer();
    if (context.isNotEmpty) userMessage.write('[CONTEXT] $context\n');
    if (medContext.isNotEmpty) userMessage.write('[DATASET_MEDICINES] $medContext\n');
    if (history.isNotEmpty) userMessage.write('[HISTORY]\n$history\n');
    userMessage.write('$stageTag\n');
    userMessage.write('$langRule\n');
    userMessage.write(_sanitizeInput(rawInput));

    try {
      final response = await _httpClient
          .post(
            Uri.parse(ApiConfig.freeModelEndpoint),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${ApiConfig.freeModelApiKey}',
            },
            body: jsonEncode({
              'model': ApiConfig.freeModelModel,
              'messages': [
                {'role': 'system', 'content': _buildSystemPrompt(language)},
                {'role': 'user', 'content': userMessage.toString()},
              ],
              'temperature': 0.4,
              'max_tokens': isSummaryTurn ? 240 : ApiConfig.freeModelMaxOutputTokens,
            }),
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode != 200) {
        AppLogger.warn(
          LogCategory.lifecycle,
          '[AI] FreeModel HTTP ${response.statusCode}: '
          '${response.body.length > 200 ? response.body.substring(0, 200) : response.body}',
        );
        return null;
      }

      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final usage = json['usage'] as Map<String, dynamic>?;
      await FreeModelBudget.instance.record(
        (usage?['total_tokens'] as num?)?.toInt() ?? 0,
      );

      final choices = json['choices'] as List<dynamic>?;
      if (choices == null || choices.isEmpty) return null;

      final message = choices[0]['message'] as Map<String, dynamic>?;
      final text = (message?['content'] as String?)?.trim();
      if (text != null && text.isNotEmpty) return text;
    } catch (e) {
      AppLogger.warn(LogCategory.lifecycle, '[AI] FreeModel error: $e');
    }
    return null;
  }

  // ══════════════════════════════════════════════════════
  //  AZURE OPENAI (LEGACY FALLBACK)
  // ══════════════════════════════════════════════════════

  /// Call Azure OpenAI chat completions endpoint.
  Future<String?> _callAzureOpenAi(
    String rawInput,
    DetectedLanguage language,
  ) async {
    final results = await Future.wait<String>([
      _buildContext(language),
      _lookupDatasetMedicines(rawInput),
    ]);
    final context = results[0];
    final medContext = results[1];
    final history = _memory.getFormattedHistory();

    // Build user message with context
    final langRule = language == DetectedLanguage.english
        ? '[REPLY_LANG] User spoke in ENGLISH. Reply ONLY in clear English (zero Hindi words).'
        : '[REPLY_LANG] User spoke in HINGLISH/HINDI. Reply in natural Hindi using Devanagari script (keep medicine names in English).';

    final userMessage = StringBuffer();
    if (context.isNotEmpty) userMessage.write('[CONTEXT] $context\n');
    if (medContext.isNotEmpty) userMessage.write('[DATASET_MEDICINES] $medContext\n');
    if (history.isNotEmpty) userMessage.write('[HISTORY]\n$history\n');
    userMessage.write('$langRule\n');
    userMessage.write(_sanitizeInput(rawInput));

    // Azure OpenAI chat completions format
    final isGitHubToken = ApiConfig.azureOpenAiKey.startsWith('ghp_') || ApiConfig.azureOpenAiKey.startsWith('github_pat_');

    final requestBody = jsonEncode({
      'messages': [
        {'role': 'system', 'content': _buildSystemPrompt(language)},
        {'role': 'user', 'content': userMessage.toString()},
      ],
      'temperature': 0.6,
      'max_tokens': 500,
      if (isGitHubToken) 'model': 'gpt-4o', // GitHub endpoint requires model parameter
    });

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'api-key': ApiConfig.azureOpenAiKey,
    };
    if (isGitHubToken) {
      headers['Authorization'] = 'Bearer ${ApiConfig.azureOpenAiKey}';
    }

    final response = await http.post(
      Uri.parse(ApiConfig.azureOpenAiEndpoint),
      headers: headers,
      body: requestBody,
    );

    if (response.statusCode != 200) {
      AppLogger.warn(
        LogCategory.lifecycle,
        '[AI] Azure OpenAI HTTP ${response.statusCode}: '
        '${response.body.length > 200 ? response.body.substring(0, 200) : response.body}',
      );
      return null;
    }

    // Parse: choices[0].message.content
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = json['choices'] as List<dynamic>?;
    if (choices == null || choices.isEmpty) return null;

    final message = choices[0]['message'] as Map<String, dynamic>?;
    if (message == null) return null;

    final text = (message['content'] as String?)?.trim();
    return text;
  }

  // ══════════════════════════════════════════════════════
  //  GEMINI (SECONDARY FALLBACK AI)
  // ══════════════════════════════════════════════════════

  /// Call Gemini API as fallback if Azure OpenAI is not available.
  Future<String?> _callGemini(
    String rawInput,
    String normalizedInput,
    DetectedLanguage language,
  ) async {
    final context = await _buildContext(language);
    final medContext = await _lookupDatasetMedicines(rawInput);
    final history = _memory.getFormattedHistory();

    final langRule = language == DetectedLanguage.english
        ? '[REPLY_LANG] User spoke in ENGLISH. Reply ONLY in clear English (zero Hindi words).'
        : '[REPLY_LANG] User spoke in HINGLISH/HINDI. Reply in natural Hindi using Devanagari script (keep medicine names in English).';

    final userMessage = StringBuffer();
    if (context.isNotEmpty) userMessage.writeln('[CONTEXT] $context');
    if (medContext.isNotEmpty) userMessage.writeln('[DATASET_MEDICINES] $medContext');
    if (history.isNotEmpty) userMessage.writeln('[HISTORY]\n$history');
    userMessage.writeln(langRule);
    userMessage.writeln(_sanitizeInput(rawInput));

    final requestBody = jsonEncode({
      'systemInstruction': {
        'parts': [
          {'text': _buildSystemPrompt(language)}
        ]
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': userMessage.toString()},
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.7,
        'maxOutputTokens': 500,
      },
      'safetySettings': [
        {
          'category': 'HARM_CATEGORY_HARASSMENT',
          'threshold': 'BLOCK_ONLY_HIGH',
        },
        {
          'category': 'HARM_CATEGORY_HATE_SPEECH',
          'threshold': 'BLOCK_ONLY_HIGH',
        },
        {
          'category': 'HARM_CATEGORY_SEXUALLY_EXPLICIT',
          'threshold': 'BLOCK_ONLY_HIGH',
        },
        {
          'category': 'HARM_CATEGORY_DANGEROUS_CONTENT',
          'threshold': 'BLOCK_ONLY_HIGH',
        },
      ],
    });

    final response = await http.post(
      Uri.parse(ApiConfig.geminiEndpoint),
      headers: {'Content-Type': 'application/json'},
      body: requestBody,
    );

    if (response.statusCode != 200) {
      AppLogger.warn(
        LogCategory.lifecycle,
        '[AI] ❌ Gemini (${ApiConfig.geminiModel}) HTTP ${response.statusCode}: '
        '${response.body.length > 200 ? response.body.substring(0, 200) : response.body}',
      );
      return null;
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final candidates = json['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return null;

    final content = candidates[0]['content'] as Map<String, dynamic>?;
    if (content == null) return null;

    final parts = content['parts'] as List<dynamic>?;
    if (parts == null || parts.isEmpty) return null;

    return (parts[0]['text'] as String?)?.trim();
  }

  // ══════════════════════════════════════════════════════
  //  SAFETY LAYER
  // ══════════════════════════════════════════════════════

  /// Sanitize user input before sending to AI.
  String _sanitizeInput(String input) {
    var clean = input;

    // Remove sensitive data patterns
    clean = clean.replaceAll(RegExp(r'\b\d{10,}\b'), '[REDACTED]');
    clean = clean.replaceAll(
      RegExp(r'\b\d{4}[\s-]?\d{4}[\s-]?\d{4}[\s-]?\d{4}\b'),
      '[REDACTED]',
    );
    clean = clean.replaceAll(RegExp(r'\b[A-Z]{5}\d{4}[A-Z]\b'), '[REDACTED]');
    clean = clean.replaceAll(RegExp(r'\b\d{12}\b'), '[REDACTED]');

    // Trim excessive length
    if (clean.length > 500) clean = clean.substring(0, 500);

    return clean.trim();
  }

  /// Convert any accidental bullet points or numbered lists into one smooth,
  /// natural spoken paragraph.
  String _toNaturalParagraph(String text) {
    return text
        .replaceAll(RegExp(r'^\s*(?:[-*•]+|\d+[.)])\s*', multiLine: true), '')
        .replaceAll(RegExp(r'[*_`#]'), '')
        .replaceAll(RegExp(r'\s*\n+\s*'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }

  /// Limit AI response to N complete sentences max.
  String _limitSentences(String text, int maxSentences) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return trimmed;
    final sentences = trimmed.split(RegExp(r'(?<=[.!?।])\s+'));
    final capped = sentences.length <= maxSentences
        ? trimmed
        : sentences.take(maxSentences).join(' ');
    // Ensure we never end on a half-cut sentence if the LLM hit a token cap
    if (!RegExp(r'[.!?।]$').hasMatch(capped)) {
      final lastEnd = capped.lastIndexOf(RegExp(r'[.!?।]'));
      if (lastEnd > 0) {
        return capped.substring(0, lastEnd + 1).trim();
      }
    }
    return capped;
  }

  /// Guarantee Veda ends with a caring return question so the conversation
  /// continues naturally until the user wants to end.
  String _ensureReturnQuestion(
    String reply,
    String userInput,
    DetectedLanguage language,
  ) {
    final trimmed = reply.trim();
    if (trimmed.isEmpty || ActionHandler.isActionResponse(trimmed)) {
      return trimmed;
    }
    if (trimmed.contains('?')) return trimmed;

    final lowerIn = userInput.toLowerCase();
    const goodbyeWords = ['bye', 'goodbye', 'good night', 'shukriya', 'dhanyawad', 'thank you', 'thanks'];
    if (goodbyeWords.any((w) => lowerIn.contains(w))) {
      return trimmed;
    }

    final followUp = language == DetectedLanguage.english
        ? 'How long have you been feeling this way, and are you having any other symptoms?'
        : 'यह समस्या आपको कब से है और क्या कोई और तकलीफ़ भी महसूस हो रही है?';
    return '$trimmed $followUp';
  }

  // ══════════════════════════════════════════════════════
  //  CONTEXT BUILDER
  // ══════════════════════════════════════════════════════

  /// Extract a medicine name if the user mentioned one (with STT phonetic fixes
  /// like "pandi" -> "pan-d", "next term" -> "naxdom").
  /// Returns `(query, fromPhoneticMap)`.
  ({String query, bool trusted})? _extractMedicineQuery(String lower) {
    // 1. Common STT phonetic corrections for popular Indian medicines
    const phoneticMap = {
      'pandi': 'pan-d',
      'pandy': 'pan-d',
      'pan di': 'pan-d',
      'pandee': 'pan-d',
      'pandey': 'pan-d',
      'pan d': 'pan-d',
      'pan-d': 'pan-d',
      'pan 40': 'pan 40',
      'naxdom': 'naxdom',
      'nax dome': 'naxdom',
      'next dome': 'naxdom',
      'next term': 'naxdom',
      'nexterm': 'naxdom',
      'next turn': 'naxdom',
      'nextdom': 'naxdom',
      'nekdom': 'naxdom',
      'neck dom': 'naxdom',
      'nax term': 'naxdom',
      'nax turn': 'naxdom',
      'maxdom': 'naxdom',
      'max dome': 'naxdom',
      'naksdom': 'naxdom',
      'naxdum': 'naxdom',
      'naxdam': 'naxdom',
      'naxtom': 'naxdom',
      'dolo': 'dolo',
      'dholo': 'dolo',
      'do lo': 'dolo',
      'crocin': 'crocin',
      'crosin': 'crocin',
      'combiflam': 'combiflam',
      'combiflame': 'combiflam',
      'paracetamol': 'paracetamol',
      'cetirizine': 'cetirizine',
      'allegra': 'allegra',
      'azithral': 'azithral',
      'augmentin': 'augmentin',
      'pantocid': 'pantocid',
      'panto sid': 'pantocid',
      'pantoseed': 'pantocid',
      'pantoprazole': 'pantoprazole',
      'rantac': 'rantac',
      'ran tac': 'rantac',
      'ran tag': 'rantac',
      'digene': 'digene',
      'di gene': 'digene',
      'dygene': 'digene',
      'disprin': 'disprin',
      'saridon': 'saridon',
      'calpol': 'calpol',
      'sinarest': 'sinarest',
      'cheston': 'cheston',
      'montair': 'montair',
      'ecosprin': 'ecosprin',
      'metformin': 'metformin',
      'telma': 'telma',
    };
    for (final entry in phoneticMap.entries) {
      if (lower.contains(entry.key)) {
        return (query: entry.value, trusted: true);
      }
    }

    const nonMedicineWords = {
      'term', 'turn', 'time', 'times', 'day', 'days', 'week', 'weeks',
      'month', 'months', 'year', 'years', 'rupees', 'rs', 'inr', 'about',
      'after', 'before', 'with', 'for', 'the', 'some', 'this', 'that',
      'any', 'koi', 'kya', 'yah', 'yeh', 'kaun', 'konsi', 'medicine',
      'tablet', 'capsule', 'syrup', 'dawai', 'goli', 'wrong', 'galat',
      'only', 'just', 'around', 'nearly', 'maybe', 'almost',
    };

    // 2. "<name> <dosage>" (e.g. "naxdom 250", "dolo 650")
    final doseMatch = RegExp(
      r'\b([a-z][a-z0-9-]{3,20})\s+(?:250|500|650|1000|40|20|10|5)\b',
    ).firstMatch(lower);
    if (doseMatch != null) {
      final candidate = doseMatch.group(1)!;
      if (!nonMedicineWords.contains(candidate)) {
        return (query: candidate, trusted: false);
      }
    }

    // 3. "(ate|took|had|kha li|le li|liya|khaya) <name>"
    final verbMatch = RegExp(
      r'\b(?:ate|took|had|taken|consumed|kha li|le li|liya|khaya)\s+([a-z][a-z0-9-]{3,20})\b',
    ).firstMatch(lower);
    if (verbMatch != null) {
      final candidate = verbMatch.group(1)!;
      if (!nonMedicineWords.contains(candidate)) {
        return (query: candidate, trusted: false);
      }
    }

    // 4. Generic "<name> tablet/capsule/syrup/medicine/dawai/goli" pattern
    final medMatch = RegExp(
      r'\b([a-z][a-z0-9-]{3,20})\s+(?:tablet|capsule|syrup|medicine|dawai|goli|tab|cap)\b',
    ).firstMatch(lower);
    if (medMatch != null) {
      final candidate = medMatch.group(1)!;
      if (!nonMedicineWords.contains(candidate)) {
        return (query: candidate, trusted: false);
      }
    }
    return null;
  }

  /// Map symptoms in [lower] to a primary Indian Medicines Dataset search term.
  String? _symptomQuery(String lower) {
    if (lower.contains('vertigo') ||
        lower.contains('chakkar') ||
        lower.contains('dizz')) {
      return 'betahistine';
    } else if (lower.contains('running nose') ||
        lower.contains('runny nose') ||
        lower.contains('cold') ||
        lower.contains('sardi') ||
        lower.contains('zukam') ||
        lower.contains('jukam') ||
        lower.contains('sneez') ||
        lower.contains('allergy') ||
        lower.contains('जुकाम') ||
        lower.contains('सर्दी') ||
        lower.contains('नाक')) {
      return 'cetirizine';
    } else if (lower.contains('fever') ||
        lower.contains('bukhar') ||
        lower.contains('headache') ||
        lower.contains('sar dard') ||
        lower.contains('sir dard') ||
        lower.contains('body ache') ||
        lower.contains('बुखार') ||
        lower.contains('सिर दर्द')) {
      return 'paracetamol';
    } else if (lower.contains('cough') ||
        lower.contains('khansi') ||
        lower.contains('sore throat') ||
        lower.contains('gala') ||
        lower.contains('खांसी') ||
        lower.contains('गले')) {
      return 'ambroxol';
    } else if (lower.contains('acidity') ||
        lower.contains('gas') ||
        lower.contains('heartburn') ||
        lower.contains('stomach') ||
        lower.contains('pet dard') ||
        lower.contains('पेट') ||
        lower.contains('एसिडिटी')) {
      return 'pantoprazole';
    } else if (lower.contains('loose motion') ||
        lower.contains('diarrhea') ||
        lower.contains('dehydration') ||
        lower.contains('दस्त')) {
      return 'ors';
    } else if (lower.contains('vomit') ||
        lower.contains('nausea') ||
        lower.contains('ulti') ||
        lower.contains('उल्टी')) {
      return 'ondansetron';
    } else if (lower.contains('pain') ||
        lower.contains('dard') ||
        lower.contains('ache') ||
        lower.contains('sujan') ||
        lower.contains('swelling') ||
        lower.contains('joint') ||
        lower.contains('दर्द')) {
      return 'ibuprofen';
    } else if (lower.contains('itch') ||
        lower.contains('khujli') ||
        lower.contains('rash') ||
        lower.contains('खुजली')) {
      return 'cetirizine';
    } else if (lower.contains('blood pressure') ||
        lower.contains('high bp') ||
        lower.contains('hypertension')) {
      return 'amlodipine';
    } else if (lower.contains('diabetes') ||
        lower.contains('high sugar') ||
        lower.contains('blood sugar')) {
      return 'metformin';
    } else if (lower.contains('constipat') ||
        lower.contains('kabz') ||
        lower.contains('कब्ज')) {
      return 'lactulose';
    } else if (lower.contains('weakness') ||
        lower.contains('kamzori') ||
        lower.contains('tired') ||
        lower.contains('कमजोरी')) {
      return 'multivitamin';
    }
    return null;
  }

  /// Look up real Indian medicines from the backend dataset (`A_Z_medicines_dataset_of_India.csv`)
  /// for BOTH user-named medicines and current symptoms in parallel.
  Future<String> _lookupDatasetMedicines(String rawInput) async {
    final lower = rawInput.toLowerCase();

    // Red-flag symptoms (e.g. chest pain, breathing trouble, fainting) must NOT
    // receive OTC painkiller suggestions — advise immediate medical care.
    if (lower.contains('chest pain') ||
        lower.contains('seene mein dard') ||
        lower.contains('chest') ||
        lower.contains('breath') ||
        lower.contains('saans') ||
        lower.contains('faint') ||
        lower.contains('behosh')) {
      return 'URGENT RED-FLAG SYMPTOM: Do NOT suggest OTC painkillers. '
          'Comfort the user, address all symptoms they mentioned (e.g. chest pain and vertigo together), '
          'tell them to sit/lie down safely right now, and strongly advise immediate emergency medical treatment (hospital or 112).';
    }

    final namedMed = _extractMedicineQuery(lower);
    final symptom = _symptomQuery(lower);
    if (namedMed == null && symptom == null) return '';

    final futures = <Future<List<dynamic>>>[];
    if (namedMed != null) {
      futures.add(
        ApiService()
            .searchMedicines(namedMed.query)
            .timeout(const Duration(milliseconds: 1200))
            .then<List<dynamic>>((v) => v)
            .catchError((_) => <dynamic>[]),
      );
    }
    if (symptom != null) {
      futures.add(
        ApiService()
            .searchMedicines(symptom)
            .timeout(const Duration(milliseconds: 1200))
            .then<List<dynamic>>((v) => v)
            .catchError((_) => <dynamic>[]),
      );
    }

    final results = await Future.wait(futures);
    var idx = 0;
    final parts = <String>[];

    String formatMeds(List<dynamic> meds, int count) => meds.take(count).map((m) {
      final priceStr = m.price != null ? ', ₹${m.price!.toStringAsFixed(0)} INR' : '';
      final compStr = m.composition != null && m.composition!.isNotEmpty ? ' (${m.composition})' : '';
      return '${m.name}$compStr$priceStr';
    }).join('; ');

    if (namedMed != null) {
      var meds = results[idx++];
      // If extracted via regex (not phoneticMap), ensure the returned medicine
      // name actually matches the extracted word (avoids false positives like "term" -> "Termin").
      if (!namedMed.trusted) {
        final q = namedMed.query.toLowerCase();
        meds = meds
            .where((m) => (m.name as String).toLowerCase().startsWith(q))
            .toList();
      }
      if (meds.isNotEmpty) {
        parts.add(
          'User mentioned medicine "${namedMed.query}". Indian Medicines Dataset match: ${formatMeds(meds, 2)}. '
          'Explain clearly what this medicine is actually for, whether it fits their current problem or is wrong for it, and advise verifying with a doctor.',
        );
      }
    }

    if (symptom != null) {
      final meds = results[idx++];
      if (meds.isNotEmpty) {
        parts.add(
          'Indian Medicines Dataset options for "$symptom" (all prices in Indian Rupees ₹): ${formatMeds(meds, 2)}. '
          'Suggest 1 relevant option with its Indian Rupee price if helpful, and advise consulting a doctor to verify before taking.',
        );
      }
    }

    final combined = parts.join(' ');
    AppLogger.info(
      LogCategory.lifecycle,
      '[VEDA_TRACE] 4. DATASET      | med=${namedMed?.query ?? "none"} | symptom=${symptom ?? "none"} | found=${combined.isNotEmpty}',
    );
    return combined;
  }

  Future<String> _buildContext(DetectedLanguage language) async {
    final parts = <String>[];

    parts.add(
      language == DetectedLanguage.english
          ? 'Reply strictly in clear English only (no Hindi words).'
          : 'Reply in natural Hindi written in Devanagari script (keep common medical terms like Blood Pressure, Sugar, Doctor in English).',
    );

    // Time/date
    final now = DateTime.now();
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    parts.add(
      'Time: ${weekdays[now.weekday - 1]}, '
      '${now.day} ${months[now.month - 1]} ${now.year}, '
      '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
    );

    // User name (from ActionHandler or UserMemory)
    final userName =
        ActionHandler.instance.userName ?? UserMemoryService.instance.userName;
    if (userName != null) parts.add('User name: $userName');

    // User memory context
    final memoryContext = UserMemoryService.instance.buildContextString();
    if (memoryContext.isNotEmpty) parts.add('UserInfo: $memoryContext');

    // Health
    final profile = _healthService.profile;
    if (!profile.isEmpty) {
      final hp = <String>[];
      if (profile.age != null) hp.add('age:${profile.age}');
      if (profile.bloodGroup != null) hp.add('blood:${profile.bloodGroup}');
      if (profile.bmi != null) hp.add('BMI:${profile.bmi!.toStringAsFixed(1)}');
      parts.add('Health: ${hp.join(', ')}');
    }

    // Risk
    parts.add('Risk: ${_riskProvider.riskScore}/100 (${_riskProvider.level})');

    // Language
    parts.add('Lang: ${language.name}');

    // Modules
    parts.add(
      'Modules: ${SystemStatusManager.instance.activeModuleCount}/8 active',
    );

    // Active Medications from Database (cached for 2 min to avoid per-turn latency)
    try {
      final now = DateTime.now();
      if (_cachedUserMeds == null ||
          _cachedUserMedsAt == null ||
          now.difference(_cachedUserMedsAt!).inMinutes >= 2) {
        final userMeds = await ApiService().getUserMedications().timeout(const Duration(seconds: 2));
        _cachedUserMeds = userMeds.map((m) {
          final dose = m.dosageValue != null ? '${m.dosageValue}${m.dosageUnit ?? ""}' : '';
          return '${m.medicine.name} ($dose)'.trim();
        }).toList();
        _cachedUserMedsAt = now;
      }
      if (_cachedUserMeds != null && _cachedUserMeds!.isNotEmpty) {
        parts.add('Active Meds: ${_cachedUserMeds!.join(', ')}');
      }
    } catch (_) {
      // Ignore network errors or timeouts during context building
    }

    // Latest Vitals from HealthService (parallelized + cached for 60s)
    try {
      final now = DateTime.now();
      if (_cachedVitals == null ||
          _cachedVitalsAt == null ||
          now.difference(_cachedVitalsAt!).inSeconds >= 60) {
        final healthService = HealthService();
        final vResults = await Future.wait<dynamic>([
          healthService.getStepsToday().catchError((_) => 0),
          healthService.estimateSleep().catchError((_) => null),
          healthService.getSpO2().catchError((_) => null),
          healthService.getBloodPressure().catchError((_) => null),
          healthService.getTemperature().catchError((_) => null),
        ]);
        final steps = vResults[0] as int;
        final sleep = vResults[1] as double?;
        final spo2 = vResults[2] as double?;
        final bp = vResults[3] as double?;
        final temp = vResults[4] as double?;

        final vParts = <String>[];
        if (steps > 0) vParts.add('Steps:$steps');
        if (spo2 != null) vParts.add('SpO2:${spo2.toInt()}%');
        if (sleep != null) vParts.add('Sleep:${sleep.toStringAsFixed(1)} hrs');
        if (temp != null) vParts.add('Temp:${temp.toStringAsFixed(1)}°F');
        if (bp != null) vParts.add('BP Systolic:${bp.toInt()}');
        _cachedVitals = vParts.isNotEmpty ? 'Vitals: ${vParts.join(', ')}' : '';
        _cachedVitalsAt = now;
      }
      if (_cachedVitals != null && _cachedVitals!.isNotEmpty) {
        parts.add(_cachedVitals!);
      }
    } catch (_) {}


    return parts.join(' | ');
  }

  // ══════════════════════════════════════════════════════
  //  WARM FALLBACK
  // ══════════════════════════════════════════════════════

  Future<AiResponse> _warmFallback(
    String input,
    DetectedLanguage language,
  ) async {
    final responseText = await _localRouter.getResponse(
      input,
      language: language,
    );
    final emotion = EmotionTagger.tag(responseText);
    _memory.addTurn(input, responseText);

    AppLogger.info(
      LogCategory.lifecycle,
      '[AI] Warm fallback: "${responseText.length > 60 ? '${responseText.substring(0, 60)}...' : responseText}"',
    );

    return AiResponse(text: responseText, emotion: emotion, source: 'local');
  }

  /// Clear conversation memory.
  void clearMemory() {
    _memory.clear();
    _diagnosticTurn = 0;
  }
}

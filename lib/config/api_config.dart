import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Endpoint and credential configuration.
///
/// ─── Why every value here is a getter reading through [_env] ───
///
/// `dotenv.env` THROWS `NotInitializedError` when `dotenv.load()` has not
/// run. That is not a hypothetical: `load()` is called once in `main()`, on
/// the main isolate, and the app also runs code on a second isolate — the
/// `flutter_background_service` entry point that processes incoming SMS.
/// That isolate has its own memory and its own (unloaded) dotenv, so any
/// key read there used to throw.
///
/// The crash path was: a scam SMS arrives while the app is killed →
/// background isolate → processSms → VoiceAlertService.speakAlert →
/// VoiceEngine.initialize → ElevenLabsService.isConfigured →
/// ApiConfig.elevenLabsApiKey → NotInitializedError. There is no
/// `runZonedGuarded` on that isolate, so the error went unhandled and could
/// take the service down at precisely the moment protection was needed.
///
/// These were also `static final` fields, which Dart initialises lazily and
/// then caches. A field first touched before `load()` finished kept its
/// empty value for the rest of the process, so a late-loading .env silently
/// disabled a provider. Getters re-read the map each time; the cost is one
/// hash lookup.
///
/// Missing configuration must degrade, never throw: every `isXEnabled` flag
/// simply reports false, and callers already handle a disabled provider.
class ApiConfig {
  ApiConfig._();

  static const String baseUrl = 'https://eldercareai-1.onrender.com';

  /// Read a key from the environment, tolerating an unloaded dotenv.
  ///
  /// Returns [fallback] when dotenv was never loaded, when the key is
  /// absent, or when the value is blank.
  static String _env(String key, [String fallback = '']) {
    try {
      final raw = dotenv.env[key];
      if (raw == null) return fallback;
      final trimmed = raw.trim();
      return trimmed.isEmpty ? fallback : trimmed;
    } on Object {
      // NotInitializedError, or anything else dotenv decides to throw.
      // A configuration lookup must never be able to crash a caller.
      return fallback;
    }
  }

  /// Whether the .env file has been loaded in this isolate. Useful for
  /// diagnostics — callers should not need to branch on it.
  static bool get isEnvLoaded {
    try {
      return dotenv.isInitialized && dotenv.env.isNotEmpty;
    } on Object {
      return false;
    }
  }

  // ── Gemini AI Configuration ──
  static String get geminiApiKey => _env('GEMINI_API_KEY');

  static const String geminiModel = 'gemini-3.5-flash';

  static String get geminiEndpoint =>
      'https://generativelanguage.googleapis.com/v1beta/models/$geminiModel:generateContent?key=$geminiApiKey';

  static bool get isGeminiEnabled => geminiApiKey.isNotEmpty;

  // ── FreeModel Configuration (Primary AI brain) ──
  // One OpenAI-compatible key routing to frontier models.
  // Monthly free quota: 1M tokens (resets every month) — keep chat usage lean.
  static String get freeModelApiKey => _env('FREEMODEL_API_KEY');

  static const String freeModelBaseUrl = 'https://freemodel.in/v1';

  /// SINGLE BRAIN MODEL — do not add model fallbacks here. Every FreeModel
  /// request must hit exactly this model so the shared monthly quota stays
  /// predictable and no other provider gets billed.
  ///
  /// `claude-haiku-5.5` is on FreeModel's free-token list, is multimodal
  /// (prescription photos), and answers in ~1.5–2.5s — the fastest of the
  /// free models we tested. `gemini-3.7-flash` is NOT free (HTTP 403
  /// "needs a paid plan"), so never use it here.
  static String get freeModelModel =>
      _env('FREEMODEL_MODEL', 'claude-haiku-5.5');

  // ── Token-lean defaults ──────────────────────────────────
  // Replies are spoken aloud, so short answers are better anyway.
  /// Hard cap on generated tokens per voice reply (medium 2-3 Devanagari/English sentences).
  static const int freeModelMaxOutputTokens = 140;

  /// Hard cap on generated tokens for the child companion brain.
  static const int freeModelChildMaxOutputTokens = 120;

  /// Only the most recent turns are sent back to the model.
  static const int freeModelHistoryTurns = 2;

  /// Characters kept per history line (guard against rambling turns).
  static const int freeModelHistoryLineChars = 160;

  /// Soft monthly spend ceiling. The real FreeModel cap is 1,000,000 tokens;
  /// staying under 850K leaves ~15% headroom for estimation error.
  static const int freeModelMonthlySoftLimit = 850000;

  static bool get isFreeModelEnabled =>
      freeModelApiKey.isNotEmpty && freeModelApiKey.startsWith('fm_');

  static String get freeModelEndpoint => '$freeModelBaseUrl/chat/completions';

  // ── Azure OpenAI Configuration (Used globally by Ai Doctor) ──
  static String get azureOpenAiKey => _env('AZURE_OPENAI_KEY');

  // ── Standalone GitHub Vision Token (Used explicitly by Prescription Reader) ──
  static String get visionGithubToken => _env('VISION_GITHUB_TOKEN');

  static String get azureOpenAiResource => _env('AZURE_OPENAI_RESOURCE');

  static String get azureOpenAiDeployment =>
      _env('AZURE_OPENAI_DEPLOYMENT', 'eldercare-gpt');

  static String get azureOpenAiApiVersion =>
      _env('AZURE_OPENAI_API_VERSION', '2024-02-15-preview');

  /// Whether Azure OpenAI is configured with a real key.
  static bool get isAzureOpenAiEnabled =>
      azureOpenAiKey.isNotEmpty && azureOpenAiResource.isNotEmpty;

  /// Azure OpenAI chat completions endpoint.
  static String get azureOpenAiEndpoint {
    final key = azureOpenAiKey;
    if (key.startsWith('ghp_') || key.startsWith('github_pat_')) {
      return 'https://models.github.ai/inference/chat/completions';
    }
    return 'https://$azureOpenAiResource.openai.azure.com/openai/deployments/'
        '$azureOpenAiDeployment/chat/completions?api-version=$azureOpenAiApiVersion';
  }

  // ── Edge TTS Configuration (Free Microsoft Neural Voices) ──
  // Same voices as Azure Speech Service but FREE — no subscription key needed.
  // Connects directly to Microsoft's Edge read-aloud WebSocket service.

  // Primary voice: warm, natural Hindi female neural voice.
  static const String edgeTtsDefaultVoice = 'hi-IN-SwaraNeural';

  // Fallback voices if primary is unavailable.
  static const List<String> edgeTtsFallbackVoices = [
    'hi-IN-PallaviNeural',
    'hi-IN-MadhurNeural',
  ];

  /// Edge TTS is always enabled (no API key needed, direct WebSocket).
  static bool get isEdgeTtsEnabled => true;

  // ── Legacy Azure Speech Service Configuration (DEPRECATED — replaced by Edge TTS) ──
  static String get azureSubscriptionKey => _env('AZURE_SPEECH_KEY');

  static String get azureRegion => _env('AZURE_REGION', 'centralindia');

  static const String azureVoiceName = 'hi-IN-SwaraNeural';

  static const List<String> azureFallbackVoices = [
    'hi-IN-PallaviNeural',
    'hi-IN-MadhurNeural',
  ];

  static const String azureOutputFormat = 'audio-16khz-32kbitrate-mono-mp3';

  /// Azure TTS is now DISABLED — use Edge TTS instead.
  static bool get isAzureEnabled => false;

  static String get azureEndpoint =>
      'https://$azureRegion.tts.speech.microsoft.com/cognitiveservices/v1';

  // ── Google Cloud TTS Configuration ──
  static String get googleTtsApiKey => _env('GOOGLE_TTS_API_KEY');

  static const String googleTtsEndpoint =
      'https://texttospeech.googleapis.com/v1/text:synthesize';

  /// Whether Google Cloud TTS is configured with a real API key.
  static bool get isGoogleTtsEnabled => googleTtsApiKey.isNotEmpty;

  // Primary Google Voice — Neural2 (female, very natural)
  static const String googleVoiceName = 'hi-IN-Neural2-A';

  // ── ElevenLabs TTS Configuration ──
  static String get elevenLabsApiKey => _env('ELEVENLABS_API_KEY');

  static String get elevenLabsBaseUrl {
    final configured = _env('ELEVENLABS_BASE_URL');
    if (configured.isNotEmpty) {
      return configured.replaceAll(RegExp(r'/+$'), '');
    }
    return elevenLabsApiKey.startsWith('elk_live_')
        ? 'https://elevenlabsofficial.com'
        : 'https://api.elevenlabs.io';
  }

  // Voice ID — Simran: soft, calm, natural Indian female voice for Hindi + English.
  static const String elevenLabsFemaleVoiceId = 'EL:TRnaQb7q41oL7sV0w6Bu';

  // Voice ID — Charlie: casual, natural, conversational male voice.
  static const String elevenLabsMaleVoiceId = 'IKne3meq5aSn9XLyUdCD';

  // Model: multilingual v2 supports Hindi + English natively.
  static const String elevenLabsModel = 'eleven_multilingual_v2';

  /// Whether we are using the elevenlabsofficial.com Bearer-auth proxy (`elk_live_...`).
  static bool get isElevenLabsProxy =>
      elevenLabsApiKey.startsWith('elk_live_') ||
      elevenLabsBaseUrl.contains('elevenlabsofficial.com');

  /// Whether ElevenLabs is configured with a valid API key (`sk_...` or `elk_live_...`).
  static bool get isElevenLabsEnabled {
    final key = elevenLabsApiKey;
    return (key.startsWith('sk_') || key.startsWith('elk_live_')) &&
        key.length > 20;
  }

  /// ElevenLabs TTS endpoint.
  static String elevenLabsEndpoint(bool isMale) {
    if (isElevenLabsProxy) {
      return '$elevenLabsBaseUrl/v1/tts';
    }
    final rawId = isMale ? elevenLabsMaleVoiceId : elevenLabsFemaleVoiceId;
    final voiceId = rawId.startsWith('EL:') ? rawId.substring(3) : rawId;
    return 'https://api.elevenlabs.io/v1/text-to-speech/$voiceId?optimize_streaming_latency=3';
  }

  // ── APILayer Number Verification API ──
  static String get abstractPhoneApiKey => _env('APILAYER_API_KEY');

  /// Whether APILayer Number Verification API is configured.
  static bool get isAbstractPhoneEnabled => abstractPhoneApiKey.isNotEmpty;

  /// APILayer Number Verification endpoint.
  static String abstractPhoneEndpoint(String phone) =>
      'https://api.apilayer.com/number_verification/validate?number=$phone';
}

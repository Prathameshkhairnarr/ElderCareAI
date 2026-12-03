import 'package:flutter_dotenv/flutter_dotenv.dart';

class ApiConfig {
  static const String baseUrl = 'https://eldercare-veda.duckdns.org';

  // ── Gemini AI Configuration ──
  static final String geminiApiKey = dotenv.env['GEMINI_API_KEY'] ?? '';

  static const String geminiModel = 'gemini-3.5-flash';

  static String get geminiEndpoint =>
      'https://generativelanguage.googleapis.com/v1beta/models/$geminiModel:generateContent?key=$geminiApiKey';

  // ── FreeModel Configuration (Primary AI brain) ──
  // One OpenAI-compatible key routing to frontier models.
  // Monthly free quota: 1M tokens (resets every month) — keep chat usage lean.
  static final String freeModelApiKey =
      dotenv.env['FREEMODEL_API_KEY'] ?? '';

  static const String freeModelBaseUrl = 'https://freemodel.in/v1';

  /// SINGLE BRAIN MODEL — do not add model fallbacks here. Every FreeModel
  /// request must hit exactly this model so the shared monthly quota stays
  /// predictable and no other provider gets billed.
  ///
  /// `claude-haiku-5.5` is on FreeModel's free-token list, is multimodal
  /// (prescription photos), and answers in ~1.5–2.5s — the fastest of the
  /// free models we tested. `gemini-3.7-flash` is NOT free (HTTP 403
  /// "needs a paid plan"), so never use it here.
  static final String freeModelModel =
      dotenv.env['FREEMODEL_MODEL'] ?? 'claude-haiku-5.5';

  // ── Token-lean defaults ──────────────────────────────────
  // Replies are spoken aloud, so short answers are better anyway.
  /// Hard cap on generated tokens per voice reply (empathy + cause + med + 1 question).
  static const int freeModelMaxOutputTokens = 170;

  /// Hard cap on generated tokens for the child companion brain.
  static const int freeModelChildMaxOutputTokens = 120;

  /// Keep last 4 turns so Veda can summarize after 4 diagnostic questions.
  static const int freeModelHistoryTurns = 4;

  /// Characters kept per history line (guard against rambling turns).
  static const int freeModelHistoryLineChars = 120;

  /// Soft monthly spend ceiling. The real FreeModel cap is 1,000,000 tokens;
  /// staying under 850K leaves ~15% headroom for estimation error.
  static const int freeModelMonthlySoftLimit = 850000;

  static bool get isFreeModelEnabled =>
      freeModelApiKey.isNotEmpty && freeModelApiKey.startsWith('fm_');

  static String get freeModelEndpoint => '$freeModelBaseUrl/chat/completions';

  // ── Azure OpenAI Configuration (Used globally by Ai Doctor) ──
  static final String azureOpenAiKey = dotenv.env['AZURE_OPENAI_KEY'] ?? '';

  // ── Standalone GitHub Vision Token (Used explicitly by Prescription Reader) ──
  static final String visionGithubToken = dotenv.env['VISION_GITHUB_TOKEN'] ?? '';

  static final String azureOpenAiResource =
      dotenv.env['AZURE_OPENAI_RESOURCE'] ?? '';

  static final String azureOpenAiDeployment =
      dotenv.env['AZURE_OPENAI_DEPLOYMENT'] ?? 'eldercare-gpt';

  static final String azureOpenAiApiVersion =
      dotenv.env['AZURE_OPENAI_API_VERSION'] ?? '2024-02-15-preview';

  /// Whether Azure OpenAI is configured with a real key.
  static bool get isAzureOpenAiEnabled =>
      azureOpenAiKey.isNotEmpty && azureOpenAiResource.isNotEmpty;

  /// Azure OpenAI chat completions endpoint.
  static String get azureOpenAiEndpoint {
    if (azureOpenAiKey.startsWith('ghp_') ||
        azureOpenAiKey.startsWith('github_pat_')) {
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
  static final String azureSubscriptionKey =
      dotenv.env['AZURE_SPEECH_KEY'] ?? '';

  static final String azureRegion =
      dotenv.env['AZURE_REGION'] ?? 'centralindia';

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
  static final String googleTtsApiKey = dotenv.env['GOOGLE_TTS_API_KEY'] ?? '';

  static const String googleTtsEndpoint =
      'https://texttospeech.googleapis.com/v1/text:synthesize';

  /// Whether Google Cloud TTS is configured with a real API key.
  static bool get isGoogleTtsEnabled => googleTtsApiKey.isNotEmpty;

  // Primary Google Voice — Neural2 (female, very natural)
  static const String googleVoiceName = 'hi-IN-Neural2-A';

  // ── ElevenLabs TTS Configuration ──
  static final String elevenLabsApiKey = dotenv.env['ELEVENLABS_API_KEY'] ?? '';

  static final String elevenLabsBaseUrl =
      (dotenv.env['ELEVENLABS_BASE_URL'] ?? '').trim().isNotEmpty
          ? dotenv.env['ELEVENLABS_BASE_URL']!.trim().replaceAll(RegExp(r'/+$'), '')
          : (elevenLabsApiKey.startsWith('elk_live_')
              ? 'https://elevenlabsofficial.com'
              : 'https://api.elevenlabs.io');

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
  static bool get isElevenLabsEnabled =>
      (elevenLabsApiKey.startsWith('sk_') ||
          elevenLabsApiKey.startsWith('elk_live_')) &&
      elevenLabsApiKey.length > 20;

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
  static final String abstractPhoneApiKey =
      dotenv.env['APILAYER_API_KEY'] ?? '';

  /// Whether APILayer Number Verification API is configured.
  static bool get isAbstractPhoneEnabled => abstractPhoneApiKey.isNotEmpty;

  /// APILayer Number Verification endpoint.
  static String abstractPhoneEndpoint(String phone) =>
      'https://api.apilayer.com/number_verification/validate?number=$phone';
}

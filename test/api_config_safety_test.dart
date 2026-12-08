/// ApiConfig must never throw because the environment is missing.
///
/// `dotenv.env` raises NotInitializedError when `dotenv.load()` has not
/// run, and `load()` only runs in `main()` on the main isolate. The
/// background SMS isolate has its own memory and no loaded environment, so
/// reading any key there used to throw — and because that isolate has no
/// `runZonedGuarded`, the error went unhandled.
///
/// The real crash path: scam SMS while the app is killed → background
/// isolate → processSms → VoiceAlertService.speakAlert →
/// VoiceEngine.initialize → ElevenLabsService.isConfigured →
/// ApiConfig.elevenLabsApiKey → NotInitializedError.
///
/// These tests deliberately never call dotenv.load().
library;

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/config/api_config.dart';

void main() {
  group('with dotenv never loaded', () {
    test('dotenv itself still throws — the premise of these tests', () {
      // If this ever stops throwing, flutter_dotenv changed its contract
      // and the defensive layer can be revisited.
      expect(() => dotenv.env['ANYTHING'], throwsA(isA<NotInitializedError>()));
    });

    test('isEnvLoaded reports false instead of throwing', () {
      expect(ApiConfig.isEnvLoaded, isFalse);
    });

    test('every key accessor returns a value and does not throw', () {
      final readers = <String, String Function()>{
        'geminiApiKey': () => ApiConfig.geminiApiKey,
        'freeModelApiKey': () => ApiConfig.freeModelApiKey,
        'freeModelModel': () => ApiConfig.freeModelModel,
        'azureOpenAiKey': () => ApiConfig.azureOpenAiKey,
        'visionGithubToken': () => ApiConfig.visionGithubToken,
        'azureOpenAiResource': () => ApiConfig.azureOpenAiResource,
        'azureOpenAiDeployment': () => ApiConfig.azureOpenAiDeployment,
        'azureOpenAiApiVersion': () => ApiConfig.azureOpenAiApiVersion,
        'azureSubscriptionKey': () => ApiConfig.azureSubscriptionKey,
        'azureRegion': () => ApiConfig.azureRegion,
        'googleTtsApiKey': () => ApiConfig.googleTtsApiKey,
        'elevenLabsApiKey': () => ApiConfig.elevenLabsApiKey,
        'elevenLabsBaseUrl': () => ApiConfig.elevenLabsBaseUrl,
        'abstractPhoneApiKey': () => ApiConfig.abstractPhoneApiKey,
      };

      for (final entry in readers.entries) {
        expect(entry.value, returnsNormally, reason: entry.key);
        expect(entry.value(), isA<String>(), reason: entry.key);
      }
    });

    test('every endpoint builder does not throw', () {
      expect(() => ApiConfig.geminiEndpoint, returnsNormally);
      expect(() => ApiConfig.freeModelEndpoint, returnsNormally);
      expect(() => ApiConfig.azureOpenAiEndpoint, returnsNormally);
      expect(() => ApiConfig.azureEndpoint, returnsNormally);
      expect(() => ApiConfig.elevenLabsEndpoint(true), returnsNormally);
      expect(() => ApiConfig.elevenLabsEndpoint(false), returnsNormally);
      expect(() => ApiConfig.abstractPhoneEndpoint('+919800000000'),
          returnsNormally);
    });

    test('every provider flag reports disabled rather than throwing', () {
      // This is the exact call ElevenLabsService.isConfigured makes, which
      // is what the voice alert path hit.
      expect(ApiConfig.isElevenLabsEnabled, isFalse);
      expect(ApiConfig.isElevenLabsProxy, isFalse);
      expect(ApiConfig.isGeminiEnabled, isFalse);
      expect(ApiConfig.isFreeModelEnabled, isFalse);
      expect(ApiConfig.isAzureOpenAiEnabled, isFalse);
      expect(ApiConfig.isGoogleTtsEnabled, isFalse);
      expect(ApiConfig.isAbstractPhoneEnabled, isFalse);
    });

    test('Edge TTS stays available — it needs no key', () {
      // The final fallback must survive a missing environment, otherwise a
      // scam warning cannot be spoken at all.
      expect(ApiConfig.isEdgeTtsEnabled, isTrue);
      expect(ApiConfig.edgeTtsDefaultVoice, isNotEmpty);
    });

    test('documented defaults are used, not empty strings', () {
      expect(ApiConfig.freeModelModel, 'claude-haiku-5.5');
      expect(ApiConfig.azureOpenAiDeployment, 'eldercare-gpt');
      expect(ApiConfig.azureOpenAiApiVersion, '2024-02-15-preview');
      expect(ApiConfig.azureRegion, 'centralindia');
      expect(ApiConfig.elevenLabsBaseUrl, 'https://api.elevenlabs.io');
    });

    test('baseUrl is a compile-time constant, independent of the env', () {
      expect(ApiConfig.baseUrl, startsWith('https://'));
    });
  });

  group('after dotenv is loaded', () {
    setUpAll(() {
      // testLoad parses from a string, so no asset bundle is needed.
      dotenv.testLoad(fileInput: '''
GEMINI_API_KEY=test-gemini
FREEMODEL_API_KEY=fm_testkey
FREEMODEL_MODEL=
ELEVENLABS_API_KEY=sk_abcdefghijklmnopqrstuvwxyz
AZURE_REGION=
''');
    });

    tearDownAll(() => dotenv.clean());

    test('values are read through', () {
      expect(ApiConfig.isEnvLoaded, isTrue);
      expect(ApiConfig.geminiApiKey, 'test-gemini');
      expect(ApiConfig.isGeminiEnabled, isTrue);
      expect(ApiConfig.isFreeModelEnabled, isTrue);
      expect(ApiConfig.isElevenLabsEnabled, isTrue);
    });

    test('blank values fall back to the documented default', () {
      // FREEMODEL_MODEL is present but empty; AZURE_REGION is whitespace.
      expect(ApiConfig.freeModelModel, 'claude-haiku-5.5');
      expect(ApiConfig.azureRegion, 'centralindia');
    });

    test('a key set after first access is picked up', () {
      // These were `static final` fields before, so the first read cached
      // forever: anything touched before load() finished stayed empty for
      // the life of the process.
      expect(ApiConfig.googleTtsApiKey, isEmpty);
      dotenv.testLoad(fileInput: 'GOOGLE_TTS_API_KEY=late-key\n');
      expect(ApiConfig.googleTtsApiKey, 'late-key',
          reason: 'accessors must re-read, not cache the first value');
    });
  });
}

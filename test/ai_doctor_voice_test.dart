import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/voice/ai_brain_service.dart';
import 'package:eldercare_ai/voice/edge_tts_service.dart';
import 'package:eldercare_ai/voice/elevenlabs_service.dart';
import 'package:eldercare_ai/voice/emotion_tagger.dart';
import 'package:eldercare_ai/voice/language_detector.dart';

void main() {
  group('AiBrainService.stripMedicinePrices', () {
    test('strips Indian rupee prices and Hindi price clauses', () {
      const input =
          'सिर दर्द के लिए आप Paracetamol ले सकते हैं, जिसकी कीमत लगभग 30 रुपये है। डॉक्टर से पूछ लें।';
      final cleaned = AiBrainService.stripMedicinePrices(input);
      expect(cleaned, isNot(contains('30')));
      expect(cleaned, isNot(contains('रुपये')));
      expect(cleaned, contains('Paracetamol'));
      expect(cleaned, contains('डॉक्टर से पूछ लें'));
    });

    test('strips Rs / INR / ₹ symbols while keeping dosage and emergency numbers', () {
      const input =
          'Take Dolo 650 mg (₹32 / Rs. 32 or 32 rupees). For chest pain call 112.';
      final cleaned = AiBrainService.stripMedicinePrices(input);
      expect(cleaned, contains('650 mg'));
      expect(cleaned, contains('112'));
      expect(cleaned, isNot(contains('32')));
      expect(cleaned, isNot(contains('₹')));
      expect(cleaned, isNot(contains('rupees')));
    });
  });

  group('LanguageDetector Hinglish medical queries', () {
    test('detects Romanized Hindi symptom queries as Hindi/Mixed, not English', () {
      expect(
        LanguageDetector.detect('pet me dard ho raha'),
        isNot(equals(DetectedLanguage.english)),
      );
      expect(
        LanguageDetector.detect('sar me chakkar aa raha hai'),
        isNot(equals(DetectedLanguage.english)),
      );
      expect(
        LanguageDetector.detect('bukhar lag raha hai kaunsi goli lu'),
        isNot(equals(DetectedLanguage.english)),
      );
    });

    test('keeps pure English queries as English', () {
      expect(
        LanguageDetector.detect('I have a headache since morning'),
        equals(DetectedLanguage.english),
      );
      expect(
        LanguageDetector.detect('Tell me what to do for chest pain'),
        equals(DetectedLanguage.english),
      );
    });
  });

  group('EmotionTagger Hindi & English emotion tagging', () {
    test('tags Devanagari comfort replies as reassurance', () {
      expect(
        EmotionTagger.tag('अरे, चिंता मत कीजिए! थोड़ा आराम कीजिए और पानी पी लीजिए।'),
        equals(EmotionTag.reassurance),
      );
    });

    test('tags Devanagari emergency replies as urgent', () {
      expect(
        EmotionTagger.tag('कृपया तुरंत अस्पताल जाएं या 112 पर कॉल करें।'),
        equals(EmotionTag.urgent),
      );
    });

    test('tags Devanagari warning replies as warning', () {
      expect(
        EmotionTagger.tag('सावधान रहें, यह खतरा हो सकता है।'),
        equals(EmotionTag.warning),
      );
    });
  });

  group('Expressive TTS prosody & voice settings', () {
    test('EdgeTtsService maps each emotion to distinct prosody', () {
      final reassurance = EdgeTtsService.prosodyForEmotion(EmotionTag.reassurance);
      final warning = EdgeTtsService.prosodyForEmotion(EmotionTag.warning);
      final urgent = EdgeTtsService.prosodyForEmotion(EmotionTag.urgent);
      final neutral = EdgeTtsService.prosodyForEmotion(EmotionTag.neutral);

      expect(reassurance, isNot(equals(warning)));
      expect(reassurance, isNot(equals(urgent)));
      expect(warning, isNot(equals(urgent)));
      expect(neutral.pitch, isNot(equals('-2Hz')));
    });

    test('ElevenLabsService varies stability and style by emotion', () {
      final r = ElevenLabsService.voiceSettingsForEmotion(EmotionTag.reassurance);
      final w = ElevenLabsService.voiceSettingsForEmotion(EmotionTag.warning);
      final u = ElevenLabsService.voiceSettingsForEmotion(EmotionTag.urgent);

      expect(r['style'], greaterThan(w['style'] as double));
      expect(r['stability'], lessThan(w['stability'] as double));
      expect(u['style'], greaterThan(w['style'] as double));
    });
  });
}

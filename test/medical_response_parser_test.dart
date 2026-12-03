import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/voice/medical_response_parser.dart';

void main() {
  group('MedicalResponseParser semantic routing', () {
    test('separates Hindi condition, explanation, and doctor warning cleanly', () {
      const sample =
          'ओह, यह सुनकर बहुत बुरा लगा कि आपको इतना तेज़ बुखार है, आप ज़रूर परेशान होंगे। '
          'अक्सर ऐसा बुखार किसी वायरल इन्फेक्शन, मौसम बदलने या शरीर में पानी की कमी की वजह से होता है। '
          'आप Paracetamol Tablet (500mg) ले सकते हैं, जिसकी कीमत 15 रुपये है, '
          'लेकिन लेने से पहले किसी Doctor से ज़रूर पूछ लें कि यह आपके लिए सही है या नहीं।';

      final parsed = MedicalResponseParser.parse(sample);
      expect(parsed, isNotNull);

      // Possible condition must NOT contain empathy greeting
      expect(parsed!.condition, contains('बुखार'));
      expect(parsed.condition, isNot(contains('सुनकर बहुत बुरा लगा')));

      // Explanation must contain cause + medicine info, NOT doctor warning
      expect(parsed.explanation, contains('वायरल इन्फेक्शन'));
      expect(parsed.explanation, contains('Paracetamol'));
      expect(parsed.explanation, isNot(contains('Doctor से ज़रूर पूछ लें')));
      expect(parsed.explanation, isNot(contains('सुनकर बहुत बुरा लगा')));

      // Doctor warning must ONLY contain the doctor consultation warning, NOT medicine price
      expect(parsed.doctorWarning, contains('Doctor'));
      expect(parsed.doctorWarning, isNot(contains('15 रुपये')));
      expect(parsed.doctorWarning, isNot(contains('Paracetamol')));
    });

    test('separates English condition, explanation, and doctor warning cleanly', () {
      const sample =
          "I'm sorry to hear you have severe acidity. "
          'Naxdom 250 contains naproxen which can irritate your stomach and worsen acidity. '
          'Aciban 40 costs about 73 rupees for acid relief, please consult a doctor to verify it before taking.';

      final parsed = MedicalResponseParser.parse(sample);
      expect(parsed, isNotNull);
      expect(parsed!.condition, contains('Acidity'));
      expect(parsed.condition, isNot(contains('sorry to hear')));
      expect(parsed.explanation, contains('Aciban 40'));
      expect(parsed.explanation, isNot(contains('consult a doctor')));
      expect(parsed.doctorWarning, contains('consult a doctor'));
      expect(parsed.doctorWarning, isNot(contains('73 rupees')));
    });

    test('flags emergency warnings accurately', () {
      const sample =
          'Chest pain with vertigo needs immediate care. '
          'Please sit down safely right now and go to the nearest hospital or call 112 immediately.';

      final parsed = MedicalResponseParser.parse(sample);
      expect(parsed, isNotNull);
      expect(parsed!.isEmergency, isTrue);
      expect(parsed.condition, contains('Chest Pain'));
      expect(parsed.doctorWarning, contains('112'));
    });
  });
}

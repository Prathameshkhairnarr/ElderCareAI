/// Candidate test messages for a REAL over-the-air test.
///
/// Indian carriers apply TRAI/DLT scrubbing to person-to-person SMS and
/// drop or mangle anything carrying a URL, and Google Messages adds its own
/// scam filtering on top. So the obvious phishing samples cannot actually
/// be delivered from one handset to another.
///
/// These candidates keep a real fraud MECHANISM while avoiding a link and
/// the literal token "OTP". This test confirms the engine still flags them
/// before anyone is asked to send one.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/services/sms_intelligence/sms_intelligence.dart';
import 'package:eldercare_ai/services/sms_intelligence/sms_verdict.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await SmsIntelligence.warmUp();
  });

  const unsavedSender = '+917841900001';

  final candidates = <String, String>{
    'A_payment_utility_spoof':
        'MSEB se bol raha hoon. Aapka bijli connection aaj raat 9:30 baje kat '
        'jayega. Turant Rs.4200 is number par Google Pay karo 9911224455.',
    'B_remote_access':
        'Bank verification officer bol raha hoon. AnyDesk app install karke '
        '9 digit code batao, KYC update karna hai.',
    'C_credential_hinglish':
        'Bank se bol raha hoon. Aapka account band ho jayega. Turant apna '
        'ATM pin batao warna paisa doob jayega.',
    'D_advance_fee':
        'Aapne lucky draw mein 25 lakh jeeta hai. Pehle 6500 ki processing '
        'fees is number par bhejo 7000112233, phir paisa milega.',
    'E_callback_only':
        'Income Tax Department. Aapka refund 18220 rupay approved hai. '
        'Turant call karo 8901234567 apna bank detail confirm karne ke liye.',
  };

  group('carrier-deliverable fraud candidates', () {
    candidates.forEach((name, body) {
      test('$name is flagged as fraud from an unsaved number', () {
        final v = SmsIntelligence.analyze(body, sender: unsavedSender);

        // ignore: avoid_print
        print(
          '\n[$name]\n'
          '  action=${v.action.name} category=${v.category.label} '
          'score=${v.fraudScore}\n'
          '  sender=${v.senderClass.name}\n'
          '  mechanisms=${v.mechanisms.map((m) => m.name).join(", ")}\n'
          '  elder sees: ${v.elderReason}\n'
          '  has URL: ${body.contains("http") || body.contains("www.")}\n'
          '  has "otp": ${body.toLowerCase().contains("otp")}',
        );

        expect(v.isFraud, isTrue, reason: 'must be caught');
        expect(v.alertsElder, isTrue);
        expect(body.toLowerCase(), isNot(contains('http')),
            reason: 'a URL would be scrubbed by the carrier');
        expect(body.toLowerCase(), isNot(contains('otp')),
            reason: 'the literal token trips handset-side scam filters');
      });
    });

    test('the same texts from a saved contact are not accused', () {
      // Confirms why the first live test showed Personal/categorize.
      for (final body in candidates.values) {
        final v = SmsIntelligence.analyze(
          body,
          sender: unsavedSender,
          isContact: true,
        );
        expect(v.isFraud, isFalse);
        expect(v.alertsElder, isFalse);
      }
    });
  });
}

/// Benchmark + regression gate for the SMS intelligence engine.
///
/// The assertions at the bottom are the contract. Precision is held higher
/// than recall on purpose: an elder who gets false warnings stops reading
/// warnings, which is a worse outcome than missing a borderline message
/// that the guardian still sees in the `watch` tier.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/services/sms_intelligence/sms_intelligence.dart';
import 'package:eldercare_ai/services/sms_intelligence/sms_verdict.dart';

import 'support/benchmark.dart';
import 'support/sms_corpus.dart';

void main() {
  late BenchmarkResult result;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await SmsIntelligence.warmUp();

    result = runBenchmark('SmsIntelligence (sender-first, mechanism-gated)', (s) {
      final v = SmsIntelligence.analyze(
        s.body,
        sender: s.sender,
        isContact: s.isContact,
      );
      return Prediction(
        flaggedFraud: v.alertsElder,
        raisesRiskScore: v.affectsRiskScore,
        detail: '${v.action.name} cat=${v.category.label} '
            'score=${v.fraudScore} '
            'mech=[${v.mechanisms.map((m) => m.name).join(",")}]',
      );
    });
  });

  test('report', () {
    // ignore: avoid_print
    print(result.report());
  });

  group('contract', () {
    test('no legitimate message raises a false alarm', () {
      expect(
        result.falsePositives.map((s) => s.id),
        isEmpty,
        reason: 'false positives destroy an elder trust in every later alert',
      );
    });

    test('no legitimate message inflates the risk score', () {
      expect(result.riskScoreFalsePositives.map((s) => s.id), isEmpty);
    });

    test('catches at least 90% of real fraud', () {
      expect(result.recall, greaterThanOrEqualTo(0.90),
          reason: 'missed: ${result.falseNegatives.map((s) => s.id).toList()}');
    });

    test('precision is at least 95%', () {
      expect(result.precision, greaterThanOrEqualTo(0.95));
    });

    test('beats the legacy pipeline on both axes', () {
      // Legacy measured on this same corpus: precision 73.7%, recall 70.0%.
      expect(result.precision, greaterThan(0.737));
      expect(result.recall, greaterThan(0.700));
    });
  });

  group('behavioural guarantees', () {
    test('benign categories never touch the risk score', () {
      for (final s in legitSamples) {
        final v = SmsIntelligence.analyze(s.body,
            sender: s.sender, isContact: s.isContact);
        expect(v.affectsRiskScore, isFalse,
            reason: '${s.id} (${v.category.label}) moved the risk score');
      }
    });

    test('a saved contact is never accused of fraud', () {
      final v = SmsIntelligence.analyze(
        'Beta urgent hai, apna OTP 445566 bhej do aur 5000 rupay transfer karo',
        sender: '+919822104471',
        isContact: true,
      );
      expect(v.isFraud, isFalse);
      expect(v.alertsElder, isFalse);
      expect(v.action, SmsAction.watch,
          reason: 'should still reach the guardian');
    });

    test('the same text from an unsaved number is fraud', () {
      final v = SmsIntelligence.analyze(
        'Beta urgent hai, apna OTP 445566 bhej do aur 5000 rupay transfer karo',
        sender: '+917012345678',
        isContact: false,
      );
      expect(v.isFraud, isTrue);
      expect(v.mechanisms, contains(FraudMechanism.credentialHarvest));
    });

    test('OTP messages are categorised, not dropped', () {
      final v = SmsIntelligence.analyze(
        '889213 is your OTP for login. Do not share with anyone. -SBI',
        sender: 'AD-SBIINB-S',
      );
      expect(v.category, SmsCategory.otp);
      expect(v.action, SmsAction.categorize);
    });

    test('an OTP-phishing message is caught, not filtered away', () {
      final v = SmsIntelligence.analyze(
        'Your account will be blocked. Share your OTP 482910 with our '
        'executive to keep it active. Call 8821004455 now.',
        sender: '+918821004455',
      );
      expect(v.isFraud, isTrue);
      expect(v.action, SmsAction.block);
    });

    test('promotional spam is labelled promotion, never fraud', () {
      final v = SmsIntelligence.analyze(
        'HUNGRY? FLAT 60% OFF + free delivery! Use FEAST60. '
        'Hurry, ends tonight! bit.ly/zomfeast',
        sender: 'AD-ZOMATO-P',
      );
      expect(v.isFraud, isFalse);
      expect(v.category, SmsCategory.promotional);
    });

    test('a bank anti-fraud advisory is not read as a credential request', () {
      final v = SmsIntelligence.analyze(
        'Beware of fraud! Bank never asks for OTP, PIN or CVV. Never share '
        'these with anyone. Report fraud at 18002222244. Union Bank',
        sender: 'VM-UNIONB-S',
      );
      expect(v.isFraud, isFalse);
      expect(v.mechanisms, isEmpty);
    });

    test('reputation escalates but does not fabricate', () {
      const body = 'Please review your statement at example-notice.site/view';
      const sender = '+917019998888';
      final clean = SmsIntelligence.analyze(body, sender: sender);
      final reported =
          SmsIntelligence.analyze(body, sender: sender, priorReports: 4);
      expect(reported.fraudScore, greaterThanOrEqualTo(clean.fraudScore));
    });

    test('a header the user whitelists becomes verified', () async {
      // The "not a scam" button in alerts_history_screen writes the header
      // into user_promoted_dlt_headers; the engine must honour it.
      const sender = 'VM-LOCALB';
      const body = 'Pay your pending dues of Rs.500 at localbank-pay.site/u';

      final before = SmsIntelligence.analyze(body, sender: sender);
      expect(before.senderClass, SenderClass.dltRegistered);

      await SmsIntelligence.warmUp(promotedHeaders: {'VM-LOCALB', 'LOCALB'});
      final after = SmsIntelligence.analyze(body, sender: sender);
      expect(after.senderClass, SenderClass.dltVerified);
      expect(after.isFraud, isFalse);

      // Clear it again so later tests are unaffected.
      await SmsIntelligence.warmUp(promotedHeaders: <String>{});
    });

    test('an unlisted but legitimate business sender is not fraud', () {
      // The bundled list holds a few hundred entities; India has millions.
      // "Not in our list" must stay neutral.
      final v = SmsIntelligence.analyze(
        'Your appointment with Dr. Kulkarni is confirmed for 06-Dec at 10 AM. '
        'Please arrive 15 minutes early.',
        sender: 'VM-SHRCLN-S',
      );
      expect(v.senderClass, SenderClass.dltRegistered);
      expect(v.isFraud, isFalse);
      expect(v.affectsRiskScore, isFalse);
    });

    test('substring sender matching cannot be abused', () {
      // The legacy whitelist used `senderUpper.contains(suffix)`, so any
      // header containing "VI" (Vodafone Idea) was instantly SAFE with
      // score 0 — VM-VISCAM included.
      final v = SmsIntelligence.analyze(
        'Your account is suspended. Share OTP and PIN at '
        'http://acct-restore.top to reactivate immediately.',
        sender: 'VM-VISCAM',
      );
      expect(v.senderClass, isNot(SenderClass.dltVerified));
      expect(v.isFraud, isTrue);
    });

    test('never throws on hostile input', () {
      final inputs = <String?>[
        null, '', '   ', '\u0000', 'a' * 5000,
        '₹₹₹!!!', 'http://', '......', '91', '+'
      ];
      for (final i in inputs) {
        expect(() => SmsIntelligence.analyze(i, sender: '+919999999999'),
            returnsNormally);
        expect(() => SmsIntelligence.analyze(i, sender: null), returnsNormally);
      }
    });

    test('every verdict explains itself', () {
      for (final s in allSamples) {
        final v = SmsIntelligence.analyze(s.body,
            sender: s.sender, isContact: s.isContact);
        expect(v.explanation, isNotEmpty);
        expect(v.elderReason, isNotEmpty);
        expect(v.evidence, isNotEmpty);
      }
    });
  });
}

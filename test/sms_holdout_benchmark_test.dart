/// Held-out evaluation: the honest number.
///
/// The samples in sms_corpus_holdout.dart were written after the engine and
/// were not used to tune any rule. Both the legacy pipeline and the new
/// engine are measured on exactly the same set here.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/services/sms_classifier.dart';
import 'package:eldercare_ai/services/sms_intelligence/sms_intelligence.dart';

import 'support/benchmark.dart';
import 'support/sms_corpus_holdout.dart';

/// Copied verbatim from background_service.dart::_isOtpOrCode.
bool _legacyPreFilterDrops(String? body) {
  if (body == null || body.trim().isEmpty) return true;
  final trimmed = body.trim().toLowerCase();
  if (trimmed.length < 6) return true;
  final digitCount = trimmed.replaceAll(RegExp(r'[^0-9]'), '').length;
  if (trimmed.length <= 20 && digitCount / trimmed.length > 0.6) return true;
  if (RegExp(r'\b(otp|code|verification|pin|password)\b').hasMatch(trimmed) &&
      digitCount >= 4) {
    return true;
  }
  return false;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await SmsIntelligence.warmUp();
  });

  test('held-out comparison', () {
    final legacy = runBenchmark('LEGACY on held-out', (s) {
      if (_legacyPreFilterDrops(s.body)) {
        return const Prediction(
          flaggedFraud: false,
          raisesRiskScore: false,
          detail: 'dropped by OTP pre-filter',
        );
      }
      final c = SmsClassifier.classify(s.body, sender: s.sender);
      return Prediction(
        flaggedFraud: c.isScam,
        raisesRiskScore: c.isScam,
        detail: 'score=${c.riskScore} type=${c.scamType}',
      );
    }, corpus: holdoutSamples);

    final modern = runBenchmark('SmsIntelligence on held-out', (s) {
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
    }, corpus: holdoutSamples);

    // ignore: avoid_print
    print(legacy.report());
    // ignore: avoid_print
    print(modern.report());

    expect(modern.precision, greaterThan(legacy.precision),
        reason: 'new engine must not be less precise on unseen data');
    expect(modern.recall, greaterThan(legacy.recall),
        reason: 'new engine must not catch less on unseen data');
  });

  test('held-out: precision floor holds on unseen data', () {
    final modern = runBenchmark('holdout', (s) {
      final v = SmsIntelligence.analyze(s.body,
          sender: s.sender, isContact: s.isContact);
      return Prediction(
        flaggedFraud: v.alertsElder,
        raisesRiskScore: v.affectsRiskScore,
        detail: '${v.action.name} mech=[${v.mechanisms.map((m) => m.name).join(",")}]',
      );
    }, corpus: holdoutSamples);

    expect(modern.precision, greaterThanOrEqualTo(0.90),
        reason: 'false positives: '
            '${modern.falsePositives.map((s) => s.id).toList()}');
    expect(modern.recall, greaterThanOrEqualTo(0.80),
        reason: 'missed fraud: '
            '${modern.falseNegatives.map((s) => s.id).toList()}');
  });
}

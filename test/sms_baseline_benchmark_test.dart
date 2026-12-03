/// Baseline measurement of the LEGACY pipeline (SmsClassifier + the
/// pre-classifier OTP filter that background_service.dart applies).
///
/// This file exists to document where we started. It prints a report and
/// does not assert, so it never blocks the build.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/services/sms_classifier.dart';

import 'support/benchmark.dart';

/// Copied verbatim from background_service.dart::_isOtpOrCode (private there).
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
  test('LEGACY pipeline baseline', () {
    final result = runBenchmark('LEGACY (pre-filter + SmsClassifier)', (s) {
      if (_legacyPreFilterDrops(s.body)) {
        return const Prediction(
          flaggedFraud: false,
          raisesRiskScore: false,
          detail: 'dropped by OTP pre-filter, never classified',
        );
      }
      final c = SmsClassifier.classify(s.body, sender: s.sender);
      return Prediction(
        // processSms() treats any isScam as a threat and syncs it.
        flaggedFraud: c.isScam,
        // RiskScoreEngine.recordEvent(isScam: true) bumps the score.
        raisesRiskScore: c.isScam,
        detail: 'score=${c.riskScore} type=${c.scamType} '
            'tier=${c.confidenceTier.name}',
      );
    });

    // ignore: avoid_print
    print(result.report());
  });

  test('LEGACY classifier alone, pre-filter bypassed', () {
    final result = runBenchmark('LEGACY SmsClassifier only', (s) {
      final c = SmsClassifier.classify(s.body, sender: s.sender);
      return Prediction(
        flaggedFraud: c.isScam,
        raisesRiskScore: c.isScam,
        detail: 'score=${c.riskScore} type=${c.scamType}',
      );
    });

    // ignore: avoid_print
    print(result.report());
  });
}

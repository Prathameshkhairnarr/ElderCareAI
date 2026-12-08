/// On-device verification of the SMS intelligence pipeline.
///
/// The unit tests in test/ run on the Dart VM: no real asset bundle, no
/// real SharedPreferences, no plugins. This suite runs the same pipeline on
/// the actual phone, so it covers the things only a device can show:
///
///   * assets/carrier_headers.json really loads through rootBundle, rather
///     than silently falling back to the small hardcoded entity set;
///   * processSms() survives real plugin calls (notifications, TTS,
///     contacts, SharedPreferences) in the app's own isolate;
///   * state actually persists, and the dedup ledger behaves across calls;
///   * a burst of messages is fully processed — the behaviour the removed
///     3-second debounce used to break.
///
/// Run with the phone connected:
///
///   `flutter test integration_test/sms_pipeline_test.dart -d DEVICE_ID`
library;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:eldercare_ai/services/background_service.dart';
import 'package:eldercare_ai/services/sms_intelligence/sender_identity.dart';
import 'package:eldercare_ai/services/sms_intelligence/sms_intelligence.dart';
import 'package:eldercare_ai/services/sms_intelligence/sms_verdict.dart';

import '../test/support/benchmark.dart';
import '../test/support/sms_corpus_holdout.dart';

const _riskKey = 'risk_engine_score';

Future<void> _resetState() async {
  final prefs = await SharedPreferences.getInstance();
  for (final key in [
    'processed_sms_hashes',
    'local_sms_results',
    'local_safety_alerts',
    'sms_sender_reputation',
    'risk_engine_last_scam_at',
    'risk_engine_recent_scam_count',
    'risk_engine_recent_window_start',
    'risk_engine_active_threats',
  ]) {
    await prefs.remove(key);
  }
  await prefs.setDouble(_riskKey, 0);
  await prefs.remove('jwt_token'); // keep the test offline
}

Future<double> _risk() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getDouble(_riskKey) ?? 0;
}

Future<int> _storedCount(String key) async {
  final prefs = await SharedPreferences.getInstance();
  return (prefs.getStringList(key) ?? const []).length;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await SmsIntelligence.warmUp();
  });

  setUp(() async {
    await _resetState();
  });

  group('asset-backed sender identity', () {
    testWidgets('carrier_headers.json loads from the real asset bundle',
        (tester) async {
      // SBIATM is present in assets/carrier_headers.json but NOT in the
      // hardcoded fallback set, so this only passes if the asset loaded.
      final id = SenderResolver.resolve('VM-SBIATM');
      expect(id.senderClass, SenderClass.dltVerified,
          reason: 'asset did not load; engine is running on the fallback set');
      expect(id.dltEntity, 'SBIATM');
    });

    testWidgets('TRAI category suffix is parsed', (tester) async {
      final id = SenderResolver.resolve('JD-SBIINB-S');
      expect(id.dltEntity, 'SBIINB');
      expect(id.dltCategory, 'S');
      expect(id.senderClass, SenderClass.dltVerified);
    });

    testWidgets('a 10-digit mobile is never a commercial sender',
        (tester) async {
      final id = SenderResolver.resolve('+918821004455');
      expect(id.senderClass, SenderClass.personalMobile);
      expect(id.senderClass.isUntrusted, isTrue);
    });
  });

  group('accuracy on device', () {
    testWidgets('main corpus', (tester) async {
      final r = runBenchmark('on-device, main corpus', (s) {
        final v = SmsIntelligence.analyze(s.body,
            sender: s.sender, isContact: s.isContact);
        return Prediction(
          flaggedFraud: v.alertsElder,
          raisesRiskScore: v.affectsRiskScore,
          detail: '${v.action.name} ${v.category.label} ${v.fraudScore}',
        );
      });
      debugPrint(r.report());
      expect(r.falsePositives, isEmpty);
      expect(r.recall, greaterThanOrEqualTo(0.90));
    });

    testWidgets('held-out corpus', (tester) async {
      final r = runBenchmark('on-device, held-out', (s) {
        final v = SmsIntelligence.analyze(s.body,
            sender: s.sender, isContact: s.isContact);
        return Prediction(
          flaggedFraud: v.alertsElder,
          raisesRiskScore: v.affectsRiskScore,
          detail: '${v.action.name} ${v.category.label} ${v.fraudScore}',
        );
      }, corpus: holdoutSamples);
      debugPrint(r.report());
      expect(r.precision, greaterThanOrEqualTo(0.90));
      expect(r.recall, greaterThanOrEqualTo(0.80));
    });
  });

  group('processSms end to end', () {
    testWidgets('a legitimate bank alert does not raise the risk score',
        (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_riskKey, 50); // start mid-range

      await processSms(
        'Rs.2,500.00 debited from a/c XX4521 on 03-12-26 to VPA '
        'merchant@okaxis. Not you? Call 18002586161. -HDFC Bank',
        'VM-HDFCBK',
      );

      expect(await _risk(), lessThanOrEqualTo(50.0),
          reason: 'a debit alert must never push the score up');
      expect(await _storedCount('local_sms_results'), 1,
          reason: 'it should still be filed under its category');
      expect(await _storedCount('local_safety_alerts'), 0,
          reason: 'no safety alert for a normal bank message');
    });

    testWidgets('promotional spam is filed, not alerted', (tester) async {
      await processSms(
        'HUNGRY? FLAT 60% OFF + free delivery on your next 3 orders! '
        'Use code FEAST60. Hurry, offer ends tonight! bit.ly/zomfeast',
        'AD-ZOMATO-P',
      );
      expect(await _risk(), 0.0);
      expect(await _storedCount('local_safety_alerts'), 0);
      expect(await _storedCount('local_sms_results'), 1);
    });

    testWidgets('OTP phishing raises an alert and the risk score',
        (tester) async {
      final before = await _risk();

      await processSms(
        'Dear Customer, your SBI account will be blocked today. Share your '
        'OTP 482910 with our executive to keep it active. Call 8821004455 now.',
        '+918821004455',
      );

      expect(await _risk(), greaterThan(before),
          reason: 'confirmed fraud must move the score');
      expect(await _storedCount('local_safety_alerts'), 1);

      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList('local_sms_results')!.first;
      expect(stored, contains('"isFraud":true'));
      expect(stored, contains('credentialHarvest'));
    });

    testWidgets('a legitimate OTP is categorised, never alerted',
        (tester) async {
      // The removed pre-filter used to discard this entire class of
      // message — both the safe ones and the phishing ones.
      await processSms(
        '889213 is your OTP for login. Valid 10 min. Do not share with '
        'anyone, not even bank staff. -SBI',
        'AD-SBIINB-S',
      );
      expect(await _storedCount('local_sms_results'), 1);
      expect(await _storedCount('local_safety_alerts'), 0);
      expect(await _risk(), 0.0);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('local_sms_results')!.first,
          contains('"category":"otp"'));
    });

    testWidgets('duplicate suppression works through the real ledger',
        (tester) async {
      const body = 'Your parcel is held at customs. Pay clearance duty '
          'Rs.1,850 at http://indiapost-clear.top/pay within 12 hours.';
      final prefs = await SharedPreferences.getInstance();

      expect(await claimMessageHash(prefs, messageHash(body)), isTrue);
      expect(await claimMessageHash(prefs, messageHash(body)), isFalse,
          reason: 'the same text must not be scored twice');
      expect(await claimMessageHash(prefs, messageHash('$body extra')), isTrue,
          reason: 'different text must pass');
    });

    testWidgets('a burst of 20 distinct messages is fully processed',
        (tester) async {
      // stress_test_checklist.md scenario 9. The old 3-second debounce
      // dropped everything that arrived inside the window regardless of
      // content, so most of a burst was never analysed.
      final prefs = await SharedPreferences.getInstance();
      var processed = 0;

      for (var i = 0; i < 20; i++) {
        final body = 'Your electricity bill for Nov 2026 is Rs.${1800 + i}. '
            'Due date 12-12-2026. Pay at mahadiscom.in Ref $i';
        if (await claimMessageHash(prefs, messageHash(body))) {
          await processSms(body, 'VM-MSEDCL-S');
          processed++;
        }
      }

      expect(processed, 20, reason: 'every distinct message must be analysed');
      expect(await _storedCount('local_sms_results'), 20);
      expect(await _storedCount('local_safety_alerts'), 0,
          reason: '20 legitimate bills must not produce a single alert');
      expect(await _risk(), 0.0,
          reason: 'a burst of legitimate traffic must not inflate the score');
    });

    testWidgets('a fraud burst alerts but is rate limited', (tester) async {
      for (var i = 0; i < 6; i++) {
        await processSms(
          'Congrats! Rs.${5000 + i} cashback credited. Enter your UPI PIN at '
          'http://paytm-bonus.click/claim$i to withdraw within 10 minutes.',
          '+91771200998${i % 10}',
        );
      }
      // Every one is recorded for the guardian...
      expect(await _storedCount('local_safety_alerts'), 6);
      // ...and the risk score is bounded.
      expect(await _risk(), lessThanOrEqualTo(100.0));
      expect(await _risk(), greaterThan(0.0));
    });

    testWidgets('oversized and malformed bodies do not crash the pipeline',
        (tester) async {
      await processSms('a' * 10000, 'VM-HDFCBK');
      await processSms('', '+919999999999');
      await processSms('   ', 'VM-TEST');
      await processSms('₹₹₹!!!', '');
      await processSms('http://', '+91');
      // Reaching here without an exception is the assertion.
      expect(true, isTrue);
    });

    testWidgets('sender reputation persists across calls', (tester) async {
      const sender = '+917019998888';
      for (var i = 0; i < 3; i++) {
        await processSms(
          'Your account is suspended. Share OTP and PIN at '
          'http://acct-restore.top/$i to reactivate immediately.',
          sender,
        );
      }
      final prefs = await SharedPreferences.getInstance();
      final rep = prefs.getString('sms_sender_reputation');
      expect(rep, isNotNull);
      expect(rep, contains('7019998888'));
    });
  });
}

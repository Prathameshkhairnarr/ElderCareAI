/// SMS intelligence engine — orchestrator.
///
/// Pipeline, in order:
///
///   Stage 0  sender identity        who is this, structurally?
///   Stage 1  feature extraction     links, numbers, amounts, UPI handles
///   Stage 2  fraud mechanisms       is there a way to actually be harmed?
///   Stage 3  decision matrix        combine identity with evidence
///   Stage 4  category               file it under what it is
///   Stage 5  action                 ignore / categorize / watch / warn / block
///
/// The decision matrix is the part that matters. Fraud is declared only
/// when evidence of a mechanism survives the sender's standing:
///
///   * one PRIMARY mechanism (credential harvest, payment inducement,
///     remote access) is sufficient on its own — each is an unambiguous
///     attack;
///   * a STRONG mechanism (hostile link) needs either a corroborating
///     signal or an untrusted sender;
///   * SECONDARY mechanisms (callback harvest, identity spoof) need to
///     come in pairs, from a sender with no commercial standing.
///
/// Everything that does not clear that bar becomes `watch`: recorded for
/// the guardian, invisible to the elder, and — critically — with no effect
/// on the risk score. The old engine had no such tier, so every borderline
/// message rang an alarm and pushed the score up.
library;

import 'fraud_mechanisms.dart';
import 'message_category.dart';
import 'sender_identity.dart';
import 'sms_verdict.dart';

class SmsIntelligence {
  SmsIntelligence._();

  /// Load the verified-sender list. Call once at startup; safe to repeat.
  static Future<void> warmUp({Set<String>? promotedHeaders}) =>
      SenderResolver.load(promoted: promotedHeaders);

  /// Analyse one message.
  ///
  /// [isContact] must come from the device address book. It is the single
  /// strongest signal for person-to-person traffic and cannot be inferred
  /// from the text.
  ///
  /// [priorReports] is how many times this sender has already been
  /// confirmed fraudulent, locally or by the community. Reputation
  /// escalates confidence; it never manufactures it on its own.
  static SmsVerdict analyze(
    String? body, {
    String? sender,
    bool isContact = false,
    int priorReports = 0,
    DateTime? receivedAt,
  }) {
    final text = (body ?? '').trim();
    final identity = SenderResolver.resolve(sender, isContact: isContact);

    if (text.isEmpty) {
      return SmsVerdict(
        category: SmsCategory.unknown,
        senderClass: identity.senderClass,
        mechanisms: const {},
        action: SmsAction.ignore,
        fraudScore: 0,
        evidence: const [Evidence('empty', 'no message body')],
        senderKey: identity.key,
      );
    }

    // Bound the work regardless of what arrives.
    final safe = text.length > 2000 ? text.substring(0, 2000) : text;

    final features = MessageFeatures.build(safe, identity);
    final report = FraudMechanisms.detect(features);

    final decision = _decide(
      mechanisms: report.mechanisms,
      identity: identity,
      priorReports: priorReports,
    );

    final category = MessageCategorizer.categorize(
      features,
      isFraud: decision.isFraud,
    );

    final evidence = <Evidence>[
      Evidence('sender', '${identity.raw} → ${identity.senderClass.name}'
          '${identity.dltCategory != null ? " (cat ${identity.dltCategory})" : ""}'),
      ...report.evidence,
      if (priorReports > 0)
        Evidence('reputation', '$priorReports prior fraud report(s) for this sender'),
      Evidence('decision', decision.rationale),
    ];

    return SmsVerdict(
      category: category,
      senderClass: identity.senderClass,
      mechanisms: report.mechanisms,
      action: decision.action,
      fraudScore: decision.isFraud ? decision.score : 0,
      evidence: evidence,
      senderKey: identity.key,
    );
  }

  // ─────────────────────────────────────────────────────────────────
  //  Stage 3 — decision matrix
  // ─────────────────────────────────────────────────────────────────

  static _Decision _decide({
    required Set<FraudMechanism> mechanisms,
    required SenderIdentity identity,
    required int priorReports,
  }) {
    final primary = mechanisms
        .where((m) => m.severity == Severity.primary)
        .length;
    final strong = mechanisms
        .where((m) => m.severity == Severity.strong)
        .length;
    final secondary = mechanisms
        .where((m) => m.severity == Severity.secondary)
        .length;

    final untrusted = identity.senderClass.isUntrusted;

    // A saved contact is never accused of fraud by this engine. Elders are
    // scammed by people they have saved, but a false accusation against a
    // family member is the one failure that gets the app uninstalled, so
    // suspicious contact traffic goes to `watch` for the guardian instead.
    if (identity.senderClass == SenderClass.savedContact) {
      if (primary + strong > 0) {
        return _Decision(
          isFraud: false,
          action: SmsAction.watch,
          score: 0,
          rationale: 'saved contact with fraud-shaped content — recorded for '
              'guardian review, elder not alerted',
        );
      }
      return _Decision(
        isFraud: false,
        action: SmsAction.categorize,
        score: 0,
        rationale: 'saved contact, no fraud mechanism',
      );
    }

    final fraud = primary >= 1 ||
        (strong >= 1 && (secondary >= 1 || untrusted)) ||
        (secondary >= 2 && untrusted) ||
        strong >= 2 ||
        (priorReports >= 2 && (primary + strong + secondary) >= 1);

    if (!fraud) {
      if (mechanisms.isNotEmpty) {
        return _Decision(
          isFraud: false,
          action: SmsAction.watch,
          score: 0,
          rationale: 'single uncorroborated signal '
              '(${mechanisms.map((m) => m.name).join("+")}) from a '
              '${identity.senderClass.name} sender — below the fraud bar, '
              'no alert and no risk-score change',
        );
      }
      return _Decision(
        isFraud: false,
        action: SmsAction.categorize,
        score: 0,
        rationale: 'no fraud mechanism present',
      );
    }

    // ── Confidence ──
    var score = 0;
    score += primary * 40;
    score += strong * 28;
    score += secondary * 14;
    if (untrusted) score += 10;
    score += (priorReports.clamp(0, 5)) * 4;
    score = score.clamp(25, 100);

    // Loud only when the case is overwhelming. A warn is still visible to
    // the elder; a block additionally speaks and disables links.
    final loud = primary >= 2 ||
        (primary >= 1 && (strong + secondary) >= 1) ||
        score >= 75;

    return _Decision(
      isFraud: true,
      action: loud ? SmsAction.block : SmsAction.warn,
      score: score,
      rationale: 'fraud: primary=$primary strong=$strong secondary=$secondary '
          'sender=${identity.senderClass.name}',
    );
  }
}

class _Decision {
  final bool isFraud;
  final SmsAction action;
  final int score;
  final String rationale;

  const _Decision({
    required this.isFraud,
    required this.action,
    required this.score,
    required this.rationale,
  });
}

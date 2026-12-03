/// Result types for the SMS intelligence engine.
///
/// Design note — why this is not a "scam score":
///
/// The legacy classifier asked one question, "how scammy does this text
/// look?", and accumulated keyword penalties until it crossed a threshold.
/// That design cannot tell a housing-society maintenance demand from an
/// electricity-disconnection scam, because both contain money, urgency and
/// a penalty threat. It flagged 11% of legitimate messages.
///
/// This engine asks three separate questions instead, in this order:
///
///   1. WHO sent it?      → [SenderClass]       (identity first)
///   2. WHAT kind of       → [SmsCategory]       (multi-class, not binary)
///      message is it?
///   3. Is there a real    → [FraudMechanism]    (a way to actually lose
///      way to be harmed?                        money or identity)
///
/// Fraud is only declared when a concrete mechanism is present. Urgency,
/// capital letters, "Dear Customer" and money amounts are not mechanisms —
/// they are how most legitimate Indian SMS traffic is written.
library;

/// Who sent the message. In India this is the dominant trust signal because
/// all legitimate commercial SMS is routed through TRAI's DLT registry with
/// a registered 6-character header.
enum SenderClass {
  /// In the elder's address book.
  savedContact,

  /// Valid DLT header whose entity name is a known, verified business.
  dltVerified,

  /// Valid DLT header, entity name not in our list. India has millions of
  /// registered businesses — this is the normal case for local banks,
  /// clinics, schools and regional services, and is NOT suspicious.
  dltRegistered,

  /// Valid DLT header whose entity name impersonates a known brand
  /// (HDFCBNK vs HDFCBK). Strong fraud signal.
  dltLookalike,

  /// 5–6 digit numeric short code.
  shortCode,

  /// Ordinary 10-digit Indian mobile number. Legitimate businesses cannot
  /// send commercial SMS from these, so a "bank" message from one is a
  /// spoof by construction.
  personalMobile,

  /// Non-Indian number.
  international,

  /// Could not be determined.
  unknown;

  /// Senders that cannot carry commercial authority.
  bool get isUntrusted =>
      this == personalMobile ||
      this == international ||
      this == dltLookalike ||
      this == unknown;

  /// Senders whose commercial messages are presumptively legitimate.
  bool get isCommercial =>
      this == dltVerified || this == dltRegistered || this == shortCode;
}

/// What kind of message this is. Most traffic is one of the benign
/// categories; `fraud` is deliberately rare.
enum SmsCategory {
  /// One-time password / verification code delivery.
  otp,

  /// Debit, credit, balance, payment or investment confirmation.
  transaction,

  /// Order, shipment or delivery status.
  delivery,

  /// Bills, recharges, plans, appointments, tickets, government notices.
  serviceInfo,

  /// Marketing, offers, discounts, loan and insurance ads. Annoying, not
  /// dangerous — this is the bucket that used to be mislabelled as scam.
  promotional,

  /// Person-to-person message.
  personal,

  /// A real fraud attempt.
  fraud,

  /// Nothing matched.
  unknown;

  String get label => switch (this) {
        otp => 'OTP',
        transaction => 'Transaction',
        delivery => 'Delivery',
        serviceInfo => 'Service',
        promotional => 'Promotion',
        personal => 'Personal',
        fraud => 'Fraud',
        unknown => 'Other',
      };

  /// Hindi/Hinglish label for elder-facing UI.
  String get labelHi => switch (this) {
        otp => 'OTP',
        transaction => 'Lenden',
        delivery => 'Delivery',
        serviceInfo => 'Suchna',
        promotional => 'Vigyapan',
        personal => 'Niji',
        fraud => 'Dhokha',
        unknown => 'Anya',
      };
}

/// A concrete way the recipient can be harmed if they comply. Fraud requires
/// at least one of these; keyword atmosphere does not count.
enum FraudMechanism {
  /// Asks the user to reveal an OTP, PIN, CVV, password, card number,
  /// Aadhaar or PAN to the sender.
  credentialHarvest(Severity.primary, 'Aapse OTP/PIN maanga ja raha hai'),

  /// Asks the user to send money to claim something, avoid a threat, or
  /// unlock a benefit — to a destination that carries no commercial
  /// authority.
  paymentInducement(Severity.primary, 'Paise bhejne ke liye kaha ja raha hai'),

  /// Asks the user to install an APK or a remote-access tool (AnyDesk,
  /// TeamViewer, QuickSupport). Hands the phone to the attacker.
  remoteAccessOrApk(Severity.primary, 'App install karane ki koshish'),

  /// Contains a link that is hostile: a brand lookalike domain, a
  /// high-abuse TLD, or an unrelated domain in a message claiming to be
  /// from a bank or the government.
  hostileLink(Severity.strong, 'Khatarnak link'),

  /// Asks the user to call or WhatsApp a personal number about a banking,
  /// government or law-enforcement matter — the setup for a vishing call.
  callbackHarvest(Severity.secondary, 'Nijee number par call karane ko kaha'),

  /// Claims to be a bank, government body, regulator or major brand from a
  /// sender that cannot be one.
  identitySpoof(Severity.secondary, 'Bank/sarkar ka naam galat use hua');

  const FraudMechanism(this.severity, this.reasonHi);

  final Severity severity;

  /// Short elder-facing reason in Hinglish.
  final String reasonHi;
}

/// How much weight a mechanism carries on its own.
enum Severity {
  /// Sufficient alone to declare fraud.
  primary,

  /// Sufficient when paired with any other signal, or an untrusted sender.
  strong,

  /// Needs corroboration.
  secondary,
}

/// What the app should actually do. Separating this from the verdict is what
/// keeps the risk score honest: only [block] and [warn] move it.
enum SmsAction {
  /// Do nothing at all. Not even a history entry.
  ignore,

  /// File it under its category. No alert, no risk score change.
  categorize,

  /// Record quietly for the guardian's review. No elder-facing alert, no
  /// risk score change. This is where "suspicious but unproven" goes —
  /// previously these fired alarms and inflated the score.
  watch,

  /// Show the elder a warning. Moves the risk score.
  warn,

  /// Loud alert, voice warning, links disabled. Moves the risk score most.
  block,
}

/// One piece of explainable evidence.
class Evidence {
  final String code;
  final String detail;
  final int weight;

  const Evidence(this.code, this.detail, {this.weight = 0});

  @override
  String toString() => weight == 0 ? '$code: $detail' : '$code: $detail (+$weight)';
}

/// The engine's full answer about one message.
class SmsVerdict {
  final SmsCategory category;
  final SenderClass senderClass;
  final Set<FraudMechanism> mechanisms;
  final SmsAction action;

  /// 0–100. Only meaningful when [isFraud]; benign categories report 0.
  final int fraudScore;

  final List<Evidence> evidence;

  /// Sender header/number as classified, for reputation tracking.
  final String senderKey;

  const SmsVerdict({
    required this.category,
    required this.senderClass,
    required this.mechanisms,
    required this.action,
    required this.fraudScore,
    required this.evidence,
    required this.senderKey,
  });

  bool get isFraud => category == SmsCategory.fraud;

  /// Whether this message should move the elder's risk score. Deliberately
  /// narrow: only confirmed fraud counts.
  bool get affectsRiskScore =>
      action == SmsAction.block || action == SmsAction.warn;

  /// Whether to show the elder an alert.
  bool get alertsElder => action == SmsAction.block || action == SmsAction.warn;

  /// Whether the guardian dashboard should see it.
  bool get visibleToGuardian => action != SmsAction.ignore &&
      action != SmsAction.categorize;

  /// One-line elder-facing explanation in Hinglish.
  String get elderReason {
    if (!isFraud) return 'Ye ${category.labelHi} message hai. Surakshit hai.';
    final ordered = mechanisms.toList()
      ..sort((a, b) => a.severity.index.compareTo(b.severity.index));
    if (ordered.isEmpty) return 'Ye message sandigdh hai.';
    return ordered.take(2).map((m) => m.reasonHi).join('. ');
  }

  /// Technical explanation for logs and the guardian view.
  String get explanation {
    final parts = <String>[
      'category=${category.label}',
      'sender=${senderClass.name}',
      if (mechanisms.isNotEmpty)
        'mechanisms=${mechanisms.map((m) => m.name).join("+")}',
      'action=${action.name}',
      'score=$fraudScore',
    ];
    final why = evidence.map((e) => e.toString()).join(' | ');
    return '${parts.join(" ")}${why.isEmpty ? "" : " :: $why"}';
  }

  @override
  String toString() => 'SmsVerdict($explanation)';
}
